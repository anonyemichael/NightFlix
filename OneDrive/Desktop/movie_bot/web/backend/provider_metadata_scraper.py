"""Public-page metadata scraper for NightFlix provider references.

Only descriptive catalogue metadata is collected. Player frames, media manifests,
stream URLs, cookies and download links are intentionally out of scope.
"""
from __future__ import annotations

import json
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


class _ApprovedHostRedirect(urllib.request.HTTPRedirectHandler):
    """Reject redirects before urllib sends a request to another host."""
    def __init__(self, approved_host: str):
        super().__init__()
        self.approved_host = approved_host

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = urllib.parse.urlsplit(newurl)
        if (target.scheme != "https" or target.hostname != self.approved_host
                or target.port not in (None, 443) or target.username or target.password):
            raise ValueError("Provider redirected outside its approved HTTPS host.")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _opener(host: str):
    return urllib.request.build_opener(_ApprovedHostRedirect(host))


class _MetadataParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.meta: dict[str, str] = {}
        self.title_parts: list[str] = []
        self.in_title = False
        self.jsonld: list[str] = []
        self._capture_jsonld = False
        self._jsonld_parts: list[str] = []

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

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() == "title":
            self.in_title = False
        if tag.lower() == "script" and self._capture_jsonld:
            self.jsonld.append("".join(self._jsonld_parts))
            self._capture_jsonld = False
            self._jsonld_parts = []

    def handle_data(self, data: str) -> None:
        if self.in_title:
            self.title_parts.append(data)
        if self._capture_jsonld:
            self._jsonld_parts.append(data)


def _provider_for(url: str) -> tuple[str, str]:
    parsed = urllib.parse.urlsplit(url)
    if (parsed.scheme != "https" or not parsed.hostname or parsed.username
            or parsed.password or parsed.port not in (None, 443)):
        raise ValueError("Only standard HTTPS provider page URLs are accepted.")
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
                    "title": node.get("name") if isinstance(node.get("name"), str) else None,
                    "description": node.get("description") if isinstance(node.get("description"), str) else None,
                    "image": image if isinstance(image, str) else None,
                }
    return {}


def _safe_metadata_url(value: str | None, base_url: str, *, allow_external: bool) -> str | None:
    if not value:
        return None
    resolved = urllib.parse.urljoin(base_url, value.strip())
    parsed = urllib.parse.urlsplit(resolved)
    if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password:
        return None
    if not allow_external and parsed.hostname.lower().rstrip(".") != urllib.parse.urlsplit(base_url).hostname:
        return None
    return resolved


def parse_metadata(html: str, page_url: str, provider: str) -> dict[str, Any]:
    parser = _MetadataParser()
    parser.feed(html)
    structured = _jsonld_metadata(parser)
    title = (structured.get("title") or parser.meta.get("og:title")
             or parser.meta.get("twitter:title") or " ".join(parser.title_parts)).strip()
    description = (structured.get("description") or parser.meta.get("og:description")
                   or parser.meta.get("description") or "").strip()
    image = structured.get("image") or parser.meta.get("og:image") or parser.meta.get("twitter:image")
    canonical = _safe_metadata_url(parser.meta.get("og:url"), page_url, allow_external=False) or page_url
    return {
        "provider": provider,
        "title": title or None,
        "description": description or None,
        "poster": _safe_metadata_url(image, page_url, allow_external=True),
        "pageUrl": canonical,
        "metadataOnly": True,
    }


def fetch_metadata(url: str) -> dict[str, Any]:
    provider, host = _provider_for(url)
    opener = _opener(host)
    robots_url = f"https://{host}/robots.txt"
    robot_parser = urllib.robotparser.RobotFileParser()
    robot_parser.set_url(robots_url)
    try:
        robot_req = urllib.request.Request(robots_url, headers={"User-Agent": USER_AGENT})
        with opener.open(robot_req, timeout=TIMEOUT) as response:
            robot_parser.parse(response.read(256_000).decode("utf-8", "replace").splitlines())
    except urllib.error.HTTPError as exc:
        if exc.code != 404:
            raise RuntimeError(f"Provider robots policy could not be checked (HTTP {exc.code}).") from exc
        robot_parser.parse([])
    except Exception as exc:
        raise RuntimeError("Provider robots policy could not be checked; request was not made.") from exc

    if not robot_parser.can_fetch(USER_AGENT, url):
        raise PermissionError("Provider robots.txt does not permit this metadata request.")

    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "text/html"})
    with opener.open(request, timeout=TIMEOUT) as response:
        content_type = response.headers.get("Content-Type", "").lower()
        if "text/html" not in content_type:
            raise ValueError("Provider page did not return HTML.")
        body = response.read(MAX_BYTES + 1)
    if len(body) > MAX_BYTES:
        raise ValueError("Provider page exceeded the metadata response size limit.")
    return parse_metadata(body.decode("utf-8", "replace"), url, provider)
