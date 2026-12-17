"""Single source catalogue for NightFlix provider capabilities.

This registry reports implemented capabilities only. External providers remain
link/metadata-only until a supported adapter is integrated and verified.
"""
from copy import deepcopy

from fastapi import APIRouter

router = APIRouter()

_REGISTRY = (
    {
        "providerId": "torrentio",
        "displayName": "Torrentio",
        "hosts": ("torrentio.strem.fun",),
        "documentationUrl": "https://torrentio.strem.fun",
        "capabilities": ("source_discovery",),
        "integrationStatus": "integrated",
        "requiresAuthorization": False,
        "healthCheckEnabled": False,
    },
    {
        "providerId": "omnisave",
        "displayName": "OmniSave",
        "hosts": ("videodownloader.site", "h5-api.aoneroom.com"),
        "documentationUrl": None,
        "capabilities": ("catalog_search", "resolve"),
        "integrationStatus": "integrated",
        "requiresAuthorization": False,
        "healthCheckEnabled": False,
    },
    {
        "providerId": "hianime",
        "displayName": "HiAnime",
        "hosts": ("hianime123.me",),
        "documentationUrl": None,
        "capabilities": ("save_link", "open_external", "public_metadata"),
        "integrationStatus": "metadata_only",
        "requiresAuthorization": False,
        "healthCheckEnabled": False,
    },
    {
        "providerId": "netnaija",
        "displayName": "NetNaija",
        "hosts": ("netnaijafilm.run",),
        "documentationUrl": None,
        "capabilities": ("save_link", "open_external", "public_metadata"),
        "integrationStatus": "metadata_only",
        "requiresAuthorization": False,
        "healthCheckEnabled": False,
    },
    {
        "providerId": "external",
        "displayName": "External link",
        "hosts": (),
        "documentationUrl": None,
        "capabilities": ("save_link", "open_external"),
        "integrationStatus": "external_only",
        "requiresAuthorization": False,
        "healthCheckEnabled": False,
    },
)

ERROR_CODES = frozenset({
    "unsupported",
    "unauthorized",
    "unavailable",
    "rate_limited",
    "malformed_response",
    "timeout",
})


def list_providers():
    return deepcopy(list(_REGISTRY))


def get_provider(provider_id):
    return next((deepcopy(item) for item in _REGISTRY if item["providerId"] == provider_id), None)


def identify_provider(host):
    normalized = (host or "").lower().rstrip(".")
    for item in _REGISTRY:
        if item["providerId"] == "external":
            continue
        if any(normalized == domain or normalized.endswith("." + domain) for domain in item["hosts"]):
            return item["providerId"], item["displayName"]
    external = get_provider("external")
    return external["providerId"], external["displayName"]


def capability_enabled(provider_id, capability):
    provider = get_provider(provider_id)
    return bool(provider and capability in provider["capabilities"])


def normalize_provider_error(error):
    """Map adapter failures to stable codes without exposing provider internals."""
    status = getattr(error, "status_code", None)
    text = str(error).lower()
    if isinstance(error, TimeoutError) or "timeout" in text or "timed out" in text:
        return "timeout"
    if status in (401, 403) or "unauthorized" in text or "forbidden" in text:
        return "unauthorized"
    if status == 429 or "rate limit" in text:
        return "rate_limited"
    if "malformed" in text or "invalid response" in text:
        return "malformed_response"
    if status == 404 or "unsupported" in text:
        return "unsupported"
    return "unavailable"


@router.get("/api/providers")
def providers_endpoint():
    return {"status": "success", "providers": list_providers(), "errorCodes": sorted(ERROR_CODES)}
