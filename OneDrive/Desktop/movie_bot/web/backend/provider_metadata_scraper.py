"""Public-page metadata scraper for NightFlix provider references.

This module extracts descriptive catalogue metadata only. It deliberately does
not inspect iframe/player markup, media manifests, stream URLs, cookies, or
download links. It also does not bypass site restrictions or browser challenges.
"""
from __future__ import annotations

import json
import re
import urllib.error
import urllib.parse
import urllib.request
import urllib.robotparser
from html.parser import HTMLParser
from typing import Any

PROVIDERS = {
    "netnaija": {"host": "netnaijafilm.run"},
    "hianime": {"host": "hianime123.me"},
}
USER_AGENT = "NightFlixMetadataBot/1.0 (+https://github.com/anonyemichael/NightFlix)"
MAX_BYTES = 2_000_000
TIMEOUT = 12


class _MetadataParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.meta: dict[str, str] = {}
        self.title_parts: list[str] = []
        self.in_title = False
        self.jsonld: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        a = {k.lower(): (v or "") for k, v in attrs}
        if tag.lower() == "title":
            self.in_title = True
        if tag.lower() == "meta":
            key = (a.get("property") or a.get("name") or a.get("itemprop")).lower()
            value = a.get("content", "").strip()
            if key and value and key not in self.meta:
                self.meta[key] = value
        if tag.lower() == "script" and a.get("type", "").lower() == "application/ld+json":
            self._capture_jsonld = True
            self._jsonld_parts = []
        elif not hasattr(self, "_capture_jsonld"):
            self._capture_jsonld = False

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() == "title":
            self.in_title = False
        if tag.lower() == "script" and getattr(self, "_capture_jsonld", False):
            self.jsonld.append("".join(getattr(self, "_jsonld_parts", [])))
            self._capture_jsonld = False
            self._jsonld_parts = []

    def handle_data(self, data: str) -> None:
        if self.in_title:
            self.title_parts.append(data)
        if getattr(self, "_capture_jsonld", False):
            self._jsonld_parts.append(data)


def _provider_for(url: str) -> tuple[str, str]:
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != "https" or not parsed.hostname:
        raise ValueError("Only HTTPS provider pages are accepted.")
    host = parsed.hostname.lower().rstrip(".")
    for name, config in PROVIDERS.items():
        if host == config["host"]:
            return name, host
    raise ValueError("URL host is not an enabled NightFlix metadata provider.")


def _jsonld_metadata(parser: _MetadataParser) -> dict[str, Any]:
    for raw in parser.jsonld:
        try:
            payload = json.loads(raw)
        except (TypeError, ValueError):
            continue
        nodes = payload if isinstance(payload, list) else [payload]
        for node in nodes:
            if not isinstance(node, dict):
                continue
            kind = node.get("@type", "")
            if isinstance(kind, list):
                kind = " ".join(map(str, kind))
            if any(t in str(kind).lower() for t in ("movie", "tvseries", "tvseason", "episode")):
                image = node.get("image")
                if isinstance(image, dict):
                    image = image.get("url")
                elif isinstance(image, list):
                    image = image[0] if image else None
                return {
                    "title": node.get("name"),
                    "description": node.get("description"),
                    "image": image if isinstance(image, str) else None,
                }
    return {}


def parse_metadata(html: str, page_url: str, provider: str) -> dict[str, Any]:
    parser = _MetadataParser()
    parser.feed(html)
    structured = _jsonld_metadata(parser)
    title = (structured.get("title") or parser.meta.get("og:title")
             or parser.meta.get("twitter:title") or " ".join(parser.title_parts)).strip()
    description = (structured.get("description") or parser.meta.get("og:description")
                   or parser.meta.get("description") or "").strip()
    image = structured.get("image") or parser.meta.get("og:image") or parser.meta.get("twitter:image")
    canonical = parser.meta.get("og:url") or page_url
    return {
        "provider": provider,
        "title": title or None,
        "description": description or None,
        "poster": urllib.parse.urljoin(page_url, image) if image else None,
        "pageUrl": canonical,
        "metadataOnly": True,
    }


def fetch_metadata(url: str) -> dict[str, Any]:
    provider, host = _provider_for(url)
    robots_url = f"https://{host}/robots.txt"
    robot_parser = urllib.robotparser.RobotFileParser()
    robot_parser.set_url(robots_url)
    try:
        robot_req = urllib.request.Request(robots_url, headers={"User-Agent": USER_AGENT})
        with urllib.request.urlopen(robot_req, timeout=TIMEOUT) as response:
            robot_parser.parse(response.read(256_000).decode("utf-8", "replace").splitlines())
    except urllib.error.HTTPError as exc:
        if exc.code not in (404,):
            raise RuntimeError(f"Provider robots policy could not be checked (HTTP {exc.code}).") from exc
        robot_parser.parse([])
    except Exception as exc:
        raise RuntimeError("Provider robots policy could not be checked; request was not made.") from exc

    if not robot_parser.can_fetch(USER_AGENT, url):
        raise PermissionError("Provider robots.txt does not permit this metadata request.")

    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "text/html"})
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
        final = urllib.parse.urlsplit(response.geturl())
        if final.scheme != "https" or final.hostname != host:
            raise ValueError("Provider redirected outside its approved host.")
        content_type = response.headers.get("Content-Type", "").lower()
        if "text/html" not in content_type:
            raise ValueError("Provider page did not return HTML.")
        body = response.read(MAX_BYTES + 1)
    if len(body) > MAX_BYTES:
        raise ValueError("Provider page exceeded the metadata response size limit.")
    html = body.decode("utf-8", "replace")
    return parse_metadata(html, url, provider)
