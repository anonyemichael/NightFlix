"""Metadata-only fetcher for explicitly allowlisted NightFlix providers.

This module never resolves media streams, manifests, iframe sources, or download
links. It fetches a bounded HTML page only after checking the provider allowlist
and robots.txt, and refuses redirects to avoid cross-host request surprises.
"""
from html.parser import HTMLParser
from urllib.error import HTTPError, URLError
from urllib.parse import urljoin, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener
import re
import socket

from provider_registry import identify_provider, get_provider

USER_AGENT = "NightFlixMetadataBot/1.0"
TIMEOUT_SECONDS = 8
MAX_HTML_BYTES = 1024 * 1024
MAX_ROBOTS_BYTES = 64 * 1024


class ProviderMetadataError(Exception):
    def __init__(self, code, message, status_code=400):
        super().__init__(message)
        self.code = code
        self.status_code = status_code


class _NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class _MetadataParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.title_parts = []
        self.in_title = False
        self.meta = {}

    def handle_starttag(self, tag, attrs):
        attrs = {str(k).lower(): v for k, v in attrs if k}
        if tag.lower() == "title":
            self.in_title = True
        if tag.lower() == "meta":
            key = (attrs.get("property") or attrs.get("name") or "").strip().lower()
            value = (attrs.get("content") or "").strip()
            if key and value and key not in self.meta:
                self.meta[key] = value

    def handle_endtag(self, tag):
        if tag.lower() == "title":
            self.in_title = False

    def handle_data(self, data):
        if self.in_title and data.strip():
            self.title_parts.append(data.strip())


def _validated_target(value):
    raw = value.strip() if isinstance(value, str) else ""
    if not raw or len(raw) > 4096 or any(ord(ch) < 33 for ch in raw):
        raise ProviderMetadataError("malformed_response", "A valid provider URL is required.")
    try:
        parsed = urlsplit(raw)
        host = (parsed.hostname or "").lower().rstrip(".")
        port = parsed.port
    except ValueError as exc:
        raise ProviderMetadataError("malformed_response", "The provider URL is malformed.") from exc
    if parsed.scheme.lower() != "https" or not host or parsed.username or parsed.password:
        raise ProviderMetadataError("unsupported", "Only credential-free HTTPS provider pages are supported.")
    if port not in (None, 443):
        raise ProviderMetadataError("unsupported", "Non-standard provider ports are not supported.")
    provider_id, _ = identify_provider(host)
    provider = get_provider(provider_id)
    if provider_id == "external" or not provider:
        raise ProviderMetadataError("unsupported", "Metadata lookup is limited to configured providers.", 404)
    return raw, parsed, host, provider


def _robots_allows(opener, page_url, host):
    robots_url = f"https://{host}/robots.txt"
    request = Request(robots_url, headers={"User-Agent": USER_AGENT})
    try:
        with opener.open(request, timeout=TIMEOUT_SECONDS) as response:
            body = response.read(MAX_ROBOTS_BYTES + 1)
            if len(body) > MAX_ROBOTS_BYTES:
                return False
            robots_text = body.decode("utf-8", "replace")
    except HTTPError as exc:
        if exc.code == 404:
            return True
        return False
    except (TimeoutError, socket.timeout) as exc:
        raise ProviderMetadataError("timeout", "The provider robots policy request timed out.", 504) from exc
    except Exception:
        return False

    from urllib.robotparser import RobotFileParser
    parser = RobotFileParser()
    parser.set_url(robots_url)
    parser.parse(robots_text.splitlines())
    return parser.can_fetch(USER_AGENT, page_url)


def _safe_image_url(value, page_url):
    if not value:
        return None
    candidate = urljoin(page_url, value.strip())
    try:
        parsed = urlsplit(candidate)
        if parsed.scheme.lower() != "https" or not parsed.hostname or parsed.username or parsed.password:
            return None
        if parsed.port not in (None, 443):
            return None
    except ValueError:
        return None
    return candidate[:2048]


def _parse_metadata(html, page_url):
    parser = _MetadataParser()
    parser.feed(html)
    meta = parser.meta
    title = (meta.get("og:title") or meta.get("twitter:title") or " ".join(parser.title_parts)).strip()
    description = (meta.get("og:description") or meta.get("description") or meta.get("twitter:description") or "").strip()
    image = meta.get("og:image") or meta.get("twitter:image") or ""
    title = re.sub(r"\s+", " ", title)[:180]
    description = re.sub(r"\s+", " ", description)[:1000]
    return {
        "title": title,
        "description": description,
        "image": _safe_image_url(image, page_url),
    }


def fetch_provider_metadata(url):
    raw, parsed, host, provider = _validated_target(url)
    opener = build_opener(_NoRedirect())
    if not _robots_allows(opener, raw, host):
        raise ProviderMetadataError("unauthorized", "The provider robots policy does not permit this metadata request.", 403)

    request = Request(raw, headers={"User-Agent": USER_AGENT, "Accept": "text/html"})
    try:
        with opener.open(request, timeout=TIMEOUT_SECONDS) as response:
            final_url = response.geturl()
            final = urlsplit(final_url)
            if final.scheme != "https" or (final.hostname or "").lower().rstrip(".") != host:
                raise ProviderMetadataError("unsupported", "Provider redirected outside its approved host.", 403)
            content_type = response.headers.get_content_type().lower()
            if content_type not in ("text/html", "application/xhtml+xml"):
                raise ProviderMetadataError("unsupported", "The provider response is not an HTML page.", 415)
            body = response.read(MAX_HTML_BYTES + 1)
            if len(body) > MAX_HTML_BYTES:
                raise ProviderMetadataError("malformed_response", "The provider page is too large to inspect.", 413)
            charset = response.headers.get_content_charset() or "utf-8"
            html = body.decode(charset, "replace")
    except HTTPError as exc:
        if 300 <= exc.code < 400:
            raise ProviderMetadataError("unsupported", "Provider redirects are not followed by metadata lookup.", 400) from exc
        raise ProviderMetadataError("unavailable", f"Provider returned HTTP {exc.code}.", 502) from exc
    except URLError as exc:
        if isinstance(exc.reason, (TimeoutError, socket.timeout)):
            raise ProviderMetadataError("timeout", "The provider page request timed out.", 504) from exc
        raise ProviderMetadataError("unavailable", "The provider page could not be reached.", 502) from exc
    except (TimeoutError, socket.timeout) as exc:
        raise ProviderMetadataError("timeout", "The provider page request timed out.", 504) from exc
    except ProviderMetadataError:
        raise
    except Exception as exc:
        raise ProviderMetadataError("unavailable", "The provider metadata request failed.", 502) from exc

    metadata = _parse_metadata(html, raw)
    return {
        "status": "success",
        "providerId": provider["providerId"],
        "providerName": provider["displayName"],
        "sourceUrl": raw,
        **metadata,
        "metadataOnly": True,
        "capabilities": ["page_metadata"],
    }
