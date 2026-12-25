# Phase 2 — Provider registry and authorized integrations

## Scope

Phase 2 provides a provider adapter contract for documented APIs and explicitly permitted media endpoints. Catalogue metadata retrieval remains separate from media resolution.

## Implemented

- Provider adapters declare an HTTPS API documentation URL and exact media hostnames.
- Wildcard, malformed, and local/private host allowlist entries are rejected.
- Resolved media URLs must match the registered provider's exact host allowlist.
- Direct endpoints must use public HTTPS, without embedded credentials or non-standard ports.
- Adapters must be explicitly registered before search or resolution.
- Rights confirmation is required at the point a media source is prepared for player/download handoff.
- Raw adapter responses cannot be handed directly to playback or download.
- Search and resolution have bounded timeouts and normalized errors.

## Provider status

| Provider | Catalogue integration | Media adapter |
| --- | --- | --- |
| HiAnime | Existing catalogue metadata/browse support | Not connected: provider API contract and approved media hostnames are not available in the project configuration. |
| NetNaija | Existing catalogue metadata/browse support | Not connected: provider API contract and approved media hostnames are not available in the project configuration. |

The player accepts validated, permitted media sources. This does not mean either catalogue provider currently supplies one.

## Remaining provider-specific integration input

The project needs the actual technical contract for each provider: official API base URL and documentation, search/resolve request and response formats, approved media hostnames, any required authentication method, and permitted playback usage. A verbal permission statement does not specify these technical details, so the app must not guess endpoints or manufacture source URLs.

Once those provider details are available, an adapter can be implemented against this contract without changing the player. Catalogue-page parsing is not a substitute for an official media API.

## Explicitly excluded

- Extracting hidden media URLs from player pages or embeds.
- Inspecting manifests or download controls on third-party pages.
- Reusing browser cookies, session tokens, or private endpoints.
- Bypassing DRM, paywalls, authentication, or other access controls.
- Adult-content sources.

## Implementation checklist

- [x] Provider adapter interface and registration.
- [x] Exact media-host validation.
- [x] HTTPS endpoint validation and rights-confirmation handoff.
- [x] Timeout and normalized error handling.
- [x] Playback/download handoff validation.
- [ ] HiAnime adapter — requires provider API contract and approved media hosts.
- [ ] NetNaija adapter — requires provider API contract and approved media hosts.
- [ ] Automated tests and CI — intentionally left for the project owner.
- [ ] Device verification — intentionally left for the project owner.
