"""Robots-aware, metadata-only catalogue listing fetcher for configured providers."""
from html.parser import HTMLParser
from urllib.error import HTTPError, URLError
from urllib.parse import urljoin, urlsplit
from urllib.request import Request, build_opener
import re
import socket

from provider_metadata import (
    MAX_HTML_BYTES, TIMEOUT_SECONDS, _NoRedirect, _robots_allows,
    _validated_target, ProviderMetadataError,
)

USER_AGENT = "NightFlixCatalogueBot/1.0"
MAX_ITEMS = 100


class _CatalogueParser(HTMLParser):
    def __init__(self, page_url, host):
        super().__init__(convert_charrefs=True)
        self.page_url = page_url
        self.host = host
        self.items = []
        self._anchor = None
        self.page_title = []
        self._in_title = False
        self._seen = set()

    def handle_starttag(self, tag, attrs):
        attrs = {str(k).lower(): v for k, v in attrs if k}
        if tag == "title":
            self._in_title = True
        if tag == "a":
            href = attrs.get("href")
            if href:
                target = urljoin(self.page_url, href.strip())
                parsed = urlsplit(target)
                if (parsed.scheme == "https" and (parsed.hostname or "").lower().rstrip(".") == self.host
                        and not parsed.username and not parsed.password and parsed.port in (None, 443)
                        and target not in self._seen and target != self.page_url):
                    self._anchor = {
                        "pageUrl": target,
                        "title": (attrs.get("title") or "").strip(),
                        "_text": [],
                        "image": None,
                    }
        elif tag == "img" and self._anchor is not None:
            raw = attrs.get("data-src") or attrs.get("src")
            if raw:
                candidate = urljoin(self.page_url, raw.strip())
                parsed = urlsplit(candidate)
                if (parsed.scheme == "https" and (parsed.hostname or "").lower().rstrip(".") == self.host
                        and not parsed.username and not parsed.password and parsed.port in (None, 443)):
                    self._anchor["image"] = candidate[:2048]

    def handle_data(self, data):
        if self._in_title and data.strip():
            self.page_title.append(data.strip())
        if self._anchor is not None and data.strip():
            self._anchor["_text"].append(data.strip())

    def handle_endtag(self, tag):
        if tag == "title":
            self._in_title = False
        if tag == "a" and self._anchor is not None:
            item = self._anchor
            title = item["title"] or re.sub(r"\\s+", " ", " ".join(item["_text"])).strip()
            title = title[:180]
            if 2 <= len(title) <= 180 and item["pageUrl"] not in self._seen:
                self._seen.add(item["pageUrl"])
                self.items.append({
                    "title": title,
                    "pageUrl": item["pageUrl"],
                    **({"image": item["image"]} if item["image"] else {}),
                })
            self._anchor = None


def parse_catalogue(html, page_url, provider_id, limit=40):
    parsed = urlsplit(page_url)
    parser = _CatalogueParser(page_url, (parsed.hostname or "").lower().rstrip("."))
    parser.feed(html)
    bounded = max(1, min(int(limit), MAX_ITEMS))
    return {
        "status": "success",
        "providerId": provider_id,
        "sourceUrl": page_url,
        "pageTitle": " ".join(parser.page_title)[:180],
        "items": parser.items[:bounded],
        "count": min(len(parser.items), bounded),
        "catalogueOnly": True,
    }


def fetch_provider_catalogue(url, limit=40):
    raw, parsed, host, provider = _validated_target(url)
    opener = build_opener(_NoRedirect())
    if not _robots_allows(opener, raw, host):
        raise ProviderMetadataError("unauthorized", "The provider robots policy does not permit this catalogue request.", 403)
    request = Request(raw, headers={"User-Agent": USER_AGENT, "Accept": "text/html,application/xhtml+xml"})
    try:
        with opener.open(request, timeout=TIMEOUT_SECONDS) as response:
            final = urlsplit(response.geturl())
            if final.scheme != "https" or (final.hostname or "").lower().rstrip(".") != host:
                raise ProviderMetadataError("unsupported", "Provider redirected outside its approved host.", 403)
            if response.headers.get_content_type().lower() not in ("text/html", "application/xhtml+xml"):
                raise ProviderMetadataError("unsupported", "The provider response is not an HTML page.", 415)
            body = response.read(MAX_HTML_BYTES + 1)
            if len(body) > MAX_HTML_BYTES:
                raise ProviderMetadataError("malformed_response", "The provider page is too large to inspect.", 413)
            charset = response.headers.get_content_charset() or "utf-8"
            html = body.decode(charset, "replace")
    except HTTPError as exc:
        raise ProviderMetadataError("unavailable", f"Provider returned HTTP {exc.code}.", 502) from exc
    except URLError as exc:
        if isinstance(exc.reason, (TimeoutError, socket.timeout)):
            raise ProviderMetadataError("timeout", "The provider catalogue request timed out.", 504) from exc
        raise ProviderMetadataError("unavailable", "The provider catalogue could not be reached.", 502) from exc
    except (TimeoutError, socket.timeout) as exc:
        raise ProviderMetadataError("timeout", "The provider catalogue request timed out.", 504) from exc
    return parse_catalogue(html, raw, provider["providerId"], limit)
