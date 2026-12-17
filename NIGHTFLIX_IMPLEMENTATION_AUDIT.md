# NightFlix implementation audit — Phase 0

Audited against the repository state on 2026-12-17.

## Repository baseline
- Default branch: `main`
- Audited commit: `d13c7abb32589f6e09f63c47e467b98142022570`
- Working branch: `implementation/phase-0-audit-phase-1-omnisave`
- Repository contains Flutter Android, Python FastAPI desktop backend, React/Electron frontend, a separate Dart download-engine package, and one Android APK workflow.

## Architecture confirmed
- Android app: `OneDrive/Desktop/movie_bot/movie_app_android`
- Android local API: `lib/backend/server.dart`; binds to loopback port 8000.
- Android metadata/source integration: `lib/backend/sources.dart`
- Android native player: `lib/player/native_player.dart`
- Android downloads UI: `lib/screens/downloads_screen.dart`
- Python desktop backend: `web/backend/api.py`
- React/Electron frontend: `web/frontend/src/App.jsx`, `DownloadsPage.jsx`, `VideoPlayer.jsx`
- Separate Dart engine: `movie_download_engine/lib`; package includes engine, source adapters, torrent and anime modules, plus tests.
- Android workflow: `.github/workflows/build-android-apk.yml`

## Feature matrix (static audit)
| Area | Observed state | Evidence / follow-up |
|---|---|---|
| TMDB metadata/search | Implemented in Android source layer; search was added in commit d13c7ab | Verify key injection and runtime behavior with tests; secret values cannot be read through GitHub API. |
| Anime discovery | Implemented through AniList GraphQL in Android source layer | Verify error/empty states and cache behavior. |
| Native playback | Implemented with media_kit; resume prompt, speed and sleep timer are present | Lifecycle, subtitle/audio selection and episode progress need runtime tests. |
| Android downloads | Implemented with native sandbox and direct-transfer manager; downloads screen has pause/resume/retry/remove flows | Queue persistence and interrupted-transfer behavior need device tests. |
| Desktop downloads | Implemented in FastAPI backend with aria2-related state and endpoints | Audit security and actual engine call paths. |
| OmniSave | Legacy generic resolver and download proxy remain in the backend; a new metadata-only scraper now supports the two configured provider hosts through `/api/providers/metadata`. | Scraper extracts title, synopsis, and poster metadata only; it does not inspect player frames, manifests, stream URLs, or download links. Provider live access remains unverified. |
| Android cloud status | Disconnected/hard-coded: `GET /api/cloud_seedbox/status` returns offline | Must not report connected until backed by a verified authenticated status contract. |
| Android folder selection | Not implemented: `POST /api/settings/choose_folder` returns an error and fixed Download/NightFlix location | Needs Storage Access Framework and persisted URI grants. |
| Desktop cloud seedbox | Partially implemented against configured URL; status and enqueue paths exist | Auth, ownership, idempotency, timeout and secret handling need verification. |
| Library/history | My List exists; player resume uses local preferences | A unified saved-links/history model and episode-specific progress need verification. |
| Android/desktop parity | Partial | Android and Python expose different route behavior; OmniSave and cloud status are not equivalent. |
| Tests | Download engine has unit tests for anime, bencode, HLS, resume integrity, search quality, speed and torrent metadata | Baseline execution has not been run in this remote audit. |

## Priority findings
1. Android cloud status is hard-coded offline.
2. Android folder selection is explicitly unsupported.
3. The legacy generic OmniSave adapter and caller-supplied download proxy remain separate legacy code paths and have not been extended. The new provider scraper is host-allowlisted and metadata-only; it must not be treated as a stream resolver.
4. The Android and desktop clients do not share a complete saved-link contract.
5. Existing tests are present but have not yet been executed in a build environment.

## Audit limitations
- This is a static GitHub source audit; no device, Android emulator, desktop runtime, or backend service was available for end-to-end execution.
- No secrets were read. The GitHub connector does not expose Actions secret values.
- No APK was built, no release was created, and no changes were made to `main`.

## Phase 0 exit
The architecture and high-priority gaps are now identified. Implementation can proceed on the isolated working branch, beginning with the safe OmniSave saved-link foundation and preserving external-link-only behavior for sources without documented authorization.

## Phase 1 implementation status — OmniSave provider metadata

Implementation is in progress on the isolated working branch.

### Implemented in this update
- Added `provider_metadata_scraper.py` with HTTPS host allowlisting for NetNaija and HiAnime.
- Added robots.txt permission checks, request timeouts, response-size limits, content-type validation, and redirect-host validation.
- Extracts descriptive metadata only: page title, synopsis/description, and poster image from Open Graph, Twitter metadata, or supported JSON-LD types.
- Added `GET /api/providers/metadata?url=...` to expose the metadata scraper through the desktop FastAPI backend.
- Added unit tests for Open Graph parsing, JSON-LD parsing, relative poster URLs, and rejection of unapproved hosts/schemes. Additional cases cover credentials, nonstandard ports, and unsafe canonical/poster metadata URLs.
- Hardened redirect handling so requests are rejected before following redirects to a different host, scheme, or port; the same restriction applies to robots.txt retrieval.

### Explicitly not implemented
- No player iframe inspection, media manifest parsing, stream URL extraction, download URL extraction, DRM/access-control bypass, or provider playback integration.
- The legacy generic OmniSave resolver and download proxy remain existing separate code paths and were not expanded in this update.

### Verification still required
- The Python tests have been authored and expanded, but have not been executed in this remote editing environment. No passing test result is claimed.
- Live requests to both provider example URLs previously failed in the browser tool; the actual provider HTML structure and robots policies have not been verified.
- No APK build, merge, or release has been triggered.

### Branch and release controls
- All changes remain on `implementation/phase-0-audit-phase-1-omnisave`; `main` has not been modified.
- The branch has not been merged or released.
- Do not mark the provider integration fully verified until tests and live permitted metadata checks pass.
