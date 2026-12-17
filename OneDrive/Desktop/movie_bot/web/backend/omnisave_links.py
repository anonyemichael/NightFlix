"""Local-only OmniSave saved external links.

This module deliberately does not fetch submitted URLs or extract media. The
desktop backend is bound to loopback and exposes these records to its local UI.
"""
import ipaddress
import json
import threading
import uuid
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlsplit

from fastapi import APIRouter, Body, HTTPException

router = APIRouter()
_DATA_FILE = Path(__file__).resolve().parents[2] / "data" / "omnisave_saved_links.json"
_LOCK = threading.RLock()
_MAX_URL = 4096
_MAX_TITLE = 200
_MAX_NOTES = 2000


def _now():
    return datetime.now(timezone.utc).isoformat()


def _provider(host):
    host = (host or "").lower().rstrip(".")
    if host == "hianime123.me" or host.endswith(".hianime123.me"):
        return "hianime", "HiAnime"
    if host == "netnaijafilm.run" or host.endswith(".netnaijafilm.run"):
        return "netnaija", "NetNaija"
    return "external", "External link"


def _validate_url(value):
    if not isinstance(value, str) or not value.strip() or len(value) > _MAX_URL:
        raise HTTPException(400, "A valid HTTP or HTTPS URL is required.")
    value = value.strip()
    try:
        parsed = urlsplit(value)
        host = parsed.hostname
        if parsed.scheme.lower() not in ("http", "https") or not host:
            raise ValueError("scheme or host")
        if parsed.username is not None or parsed.password is not None:
            raise ValueError("embedded credentials")
        host = host.encode("idna").decode("ascii").lower().rstrip(".")
        port = parsed.port  # Accessing this also rejects malformed port values.
        if host in ("localhost",) or host.endswith(".localhost") or host.endswith(".local"):
            raise ValueError("local host")
        try:
            address = ipaddress.ip_address(host)
            if not address.is_global:
                raise ValueError("non-public address")
        except ValueError as exc:
            if str(exc) == "non-public address":
                raise
        scheme = parsed.scheme.lower()
        default_port = 80 if scheme == "http" else 443
        authority = f"[{host}]" if ":" in host else host
        if port is not None and port != default_port:
            authority = f"{authority}:{port}"
        path = parsed.path or "/"
        normalized = f"{scheme}://{authority}{path}"
        if parsed.query:
            normalized += f"?{parsed.query}"
        return value, host, normalized
    except (ValueError, UnicodeError):
        raise HTTPException(400, "URL must use HTTP(S), contain no credentials, and must not target a local or private host.")


def _read():
    if not _DATA_FILE.exists():
        return []
    try:
        data = json.loads(_DATA_FILE.read_text(encoding="utf-8"))
        return data if isinstance(data, list) else []
    except (OSError, json.JSONDecodeError):
        raise HTTPException(500, "Saved-link storage could not be read safely.")


def _write(items):
    _DATA_FILE.parent.mkdir(parents=True, exist_ok=True)
    tmp = _DATA_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(items, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(_DATA_FILE)


@router.get("/api/omnisave/links")
def list_saved_links():
    with _LOCK:
        return {"status": "success", "links": sorted(_read(), key=lambda x: x.get("createdAt", ""), reverse=True)}


@router.post("/api/omnisave/links")
def create_saved_link(payload: dict = Body(...)):
    url, host, normalized = _validate_url(payload.get("url"))
    title = str(payload.get("title") or "").strip()[:_MAX_TITLE]
    notes = str(payload.get("notes") or "").strip()[:_MAX_NOTES]
    provider_id, provider_name = _provider(host)
    now = _now()
    item = {
        "id": str(uuid.uuid4()), "url": url, "normalizedUrl": normalized, "host": host,
        "providerId": provider_id, "providerName": provider_name,
        "title": title, "notes": notes, "status": "external_only",
        "createdAt": now, "updatedAt": now,
    }
    with _LOCK:
        items = _read()
        if any((x.get("normalizedUrl") or x.get("url")) == normalized for x in items):
            raise HTTPException(409, "This URL is already saved.")
        items.append(item)
        _write(items)
    return {"status": "success", "link": item}


@router.patch("/api/omnisave/links/{link_id}")
def update_saved_link(link_id: str, payload: dict = Body(...)):
    with _LOCK:
        items = _read()
        item = next((x for x in items if x.get("id") == link_id), None)
        if item is None:
            raise HTTPException(404, "Saved link not found.")
        if "title" in payload:
            item["title"] = str(payload.get("title") or "").strip()[:_MAX_TITLE]
        if "notes" in payload:
            item["notes"] = str(payload.get("notes") or "").strip()[:_MAX_NOTES]
        item["updatedAt"] = _now()
        _write(items)
        return {"status": "success", "link": item}


@router.delete("/api/omnisave/links/{link_id}")
def delete_saved_link(link_id: str):
    with _LOCK:
        items = _read()
        remaining = [x for x in items if x.get("id") != link_id]
        if len(remaining) == len(items):
            raise HTTPException(404, "Saved link not found.")
        _write(remaining)
    return {"status": "success", "id": link_id}
