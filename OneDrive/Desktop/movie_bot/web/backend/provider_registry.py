"""Provider registry for NightFlix unified source integrations.

HiAnime and NetNaija expose saved-link, external-open, and robots-aware page-metadata capabilities only. Playback and downloads remain disabled.
"""
from copy import deepcopy

from fastapi import APIRouter

router = APIRouter()

_REGISTRY = (
    {
        "providerId": "hianime",
        "displayName": "HiAnime",
        "hosts": ("hianime123.me",),
        "homepageUrl": "https://hianime123.me/",
        "documentationUrl": None,
        "capabilities": ("save_link", "open_external", "page_metadata", "catalogue_browse"),
        "plannedCapabilities": ("catalog_search", "source_selection", "playback_handoff", "authorized_download"),
        "integrationStatus": "catalogue_metadata",
        "extendedCapabilitiesRequireAuthorization": True,
        "healthCheckEnabled": False,
    },
    {
        "providerId": "netnaija",
        "displayName": "NetNaija",
        "hosts": ("netnaijafilm.run",),
        "homepageUrl": "https://netnaijafilm.run/",
        "documentationUrl": None,
        "capabilities": ("save_link", "open_external", "page_metadata", "catalogue_browse"),
        "plannedCapabilities": ("catalog_search", "source_selection", "playback_handoff", "authorized_download"),
        "integrationStatus": "catalogue_metadata",
        "extendedCapabilitiesRequireAuthorization": True,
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
