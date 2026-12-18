# Phase 2 — Provider registry and authorized integrations

## Scope

Phase 3 establishes the adapter contract for media providers that supply a documented API and explicitly authorize NightFlix playback. It does not turn catalogue-page scraping into a media resolver.

## Implemented in this phase

- Provider adapters must declare exact HTTPS media hostnames from their provider documentation.
- Wildcard host entries are rejected.
- A resolved media URL must match the adapter's exact host allowlist.
- Existing URL validation continues to reject insecure URLs, credentials, non-standard ports, and local/private destinations.
- A provider adapter must be explicitly registered before search or resolution can run.
- Rights confirmation remains required before a source can be handed to the player.
- The existing player handoff remains separate from catalogue parsing.
- Playback and download handoff now reject raw, unvalidated source objects; only sources returned through the validation path can be handed to the player or transfer manager.

## Provider status

| Provider | Catalogue | Playback adapter | Reason |
| --- | --- | --- | --- |
| HiAnime | Enabled | Disabled | No documented media API/endpoint contract or approved media-host list is present in the repository. |
| NetNaija | Enabled | Disabled | No documented media API/endpoint contract or approved media-host list is present in the repository. |

The NightFlix native player itself is available for validated, authorized sources. This does not activate either catalogue provider's playback integration.

Verbal permission is not enough to safely implement a technical adapter. The integration needs the provider's documented API specification, approved media hostnames, authentication method (if any), and playback usage terms. Do not infer stream URLs from page markup or player internals.

## Adapter implementation checklist

Every adapter registration now requires an HTTPS official documentation URL, a confirmed-authorization flag, and an exact media-host allowlist. Registration fails closed when any of these are absent or malformed.

1. Obtain the provider's official API documentation and written technical authorization.
2. Record exact approved API and media hostnames.
3. Implement `ProviderMediaAdapter` using the documented search and resolve operations only.
4. Return a `ProviderMediaSource` only when the provider explicitly supplies an authorized media endpoint.
5. Add mocked tests for search, successful resolution, provider mismatch, unlisted media hosts, malformed responses, and authorization failures.
6. Run the Flutter test suite and CI.
7. Verify playback on a test device only after automated checks pass.

## Explicitly out of scope

- Scraping video/player pages to discover hidden stream URLs.
- Extracting manifests or download links from third-party player pages.
- Reusing browser cookies, session tokens, or private endpoints.
- Circumventing DRM, paywalls, authentication, or access controls.
- Adding adult-content sources.

## Phase 2 acceptance status

- Provider registry exposes stable IDs, display names, homepage/documentation references, capabilities and integration status.
- Provider adapters are isolated behind a documented interface; player internals are not provider-specific.
- Adapter registration requires verified authorization and HTTPS API documentation.
- Exact host allowlists are enforced; wildcard and local/private host entries are rejected.
- Provider-specific capabilities remain disabled until the provider contract is documented and feature-enabled.
- Provider-specific error codes are normalized by the integration layer.

## Current blocker

The repository contains no official HiAnime or NetNaija media API documentation or approved media-host list. Therefore, their catalogue links remain browseable, but their playback adapters must stay disabled until those technical details are supplied and verified.
