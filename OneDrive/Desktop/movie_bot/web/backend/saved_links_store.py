"""Local, persistent OmniSave saved-link store for the loopback desktop backend.

This module stores user-submitted references only. It does not fetch provider pages,
resolve media streams, or download remote content.
"""
import json
import threading
import uuid
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlsplit, urlunsplit

from provider_registry import get_provider, identify_provider


class SavedLinksStore:
    def __init__(self, path):
        self.path = Path(path)
        self._lock = threading.RLock()

    def _read(self):
        try:
            raw = json.loads(self.path.read_text(encoding="utf-8"))
            return raw if isinstance(raw, list) else []
        except FileNotFoundError:
            return []
        except (OSError, ValueError) as exc:
            raise RuntimeError("Saved links storage could not be read.") from exc

    def _write(self, links):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        temporary = self.path.with_name(self.path.name + ".tmp")
        temporary.write_text(json.dumps(links, ensure_ascii=False, indent=2), encoding="utf-8")
        temporary.replace(self.path)

    @staticmethod
    def _validated_url(value):
        raw = value.strip() if isinstance(value, str) else ""
        if not raw or len(raw) > 4096:
            raise ValueError("A valid HTTP or HTTPS URL is required.")
        try:
            parsed = urlsplit(raw)
            host = parsed.hostname
            _ = parsed.port  # Validate malformed and out-of-range ports.
        except ValueError as exc:
            raise ValueError("The URL is malformed.") from exc
        if parsed.scheme.lower() not in ("http", "https") or not host:
            raise ValueError("Only HTTP and HTTPS links are supported.")
        if parsed.username is not None or parsed.password is not None:
            raise ValueError("URLs containing embedded credentials are not supported.")
        if any(ord(ch) < 33 for ch in raw):
            raise ValueError("The URL contains whitespace or control characters.")
        scheme = parsed.scheme.lower()
        host = parsed.hostname.lower().rstrip(".")
        # Canonicalize default ports and fragments identically to the Android client.
        port = parsed.port
        if (scheme == "http" and port == 80) or (scheme == "https" and port == 443):
            port = None
        host_for_url = f"[{host}]" if ":" in host and not host.startswith("[") else host
        netloc = host_for_url + (f":{port}" if port is not None else "")
        normalized = urlunsplit((
            scheme,
            netloc,
            parsed.path or "/",
            parsed.query,
            "",
        ))
        return raw, normalized, host

    @staticmethod
    def _text(value, field, limit):
        if value is None:
            return ""
        if not isinstance(value, str):
            raise ValueError(field + " must be text.")
        value = value.strip()
        if len(value) > limit:
            raise ValueError(field + " is too long.")
        return value

    def list(self):
        with self._lock:
            return sorted(self._read(), key=lambda item: item.get("createdAt", ""), reverse=True)

    def create(self, payload):
        if not isinstance(payload, dict):
            raise ValueError("A JSON object is required.")
        url, normalized, host = self._validated_url(payload.get("url"))
        title = self._text(payload.get("title"), "Title", 180)
        notes = self._text(payload.get("notes"), "Notes", 2000)
        provider_id, provider_name = identify_provider(host)
        provider = get_provider(provider_id) or {}
        record = {
            "id": uuid.uuid4().hex,
            "url": url,
            "normalizedUrl": normalized,
            "providerId": provider_id,
            "providerName": provider_name,
            "providerHomepage": provider.get("homepageUrl", ""),
            "host": host.lower().rstrip("."),
            "title": title,
            "notes": notes,
            "createdAt": datetime.now(timezone.utc).isoformat(),
            "updatedAt": datetime.now(timezone.utc).isoformat(),
            "status": "saved",
        }
        with self._lock:
            links = self._read()
            if any(item.get("normalizedUrl") == normalized for item in links):
                raise FileExistsError("This link is already saved.")
            links.insert(0, record)
            self._write(links)
        return record

    def update(self, link_id, payload):
        if not isinstance(payload, dict):
            raise ValueError("A JSON object is required.")
        title = self._text(payload.get("title"), "Title", 180)
        notes = self._text(payload.get("notes"), "Notes", 2000)
        with self._lock:
            links = self._read()
            for item in links:
                if item.get("id") == link_id:
                    item["title"] = title
                    item["notes"] = notes
                    item["updatedAt"] = datetime.now(timezone.utc).isoformat()
                    item.setdefault("createdAt", item["updatedAt"])
                    self._write(links)
                    return item
        raise KeyError(link_id)

    def delete(self, link_id):
        with self._lock:
            links = self._read()
            remaining = [item for item in links if item.get("id") != link_id]
            if len(remaining) == len(links):
                raise KeyError(link_id)
            self._write(remaining)
        return True


def is_local_client_host(host):
    """Whether a request peer is a loopback client, not a remote user."""
    return host in ("127.0.0.1", "::1", "localhost")
