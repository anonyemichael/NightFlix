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
| OmniSave | Partially implemented, but current provider adapter uses undocumented third-party endpoints and exposes download proxying | Does not meet plan's documented/authorized integration boundary. Replace with safe external-link intake and bookmarking unless an authorized API is supplied. |
| Android cloud status | Disconnected/hard-coded: `GET /api/cloud_seedbox/status` returns offline | Must not report connected until backed by a verified authenticated status contract. |
| Android folder selection | Not implemented: `POST /api/settings/choose_folder` returns an error and fixed Download/NightFlix location | Needs Storage Access Framework and persisted URI grants. |
| Desktop cloud seedbox | Partially implemented against configured URL; status and enqueue paths exist | Auth, ownership, idempotency, timeout and secret handling need verification. |
| Library/history | My List exists; player resume uses local preferences | A unified saved-links/history model and episode-specific progress need verification. |
| Android/desktop parity | Partial | Android and Python expose different route behavior; OmniSave and cloud status are not equivalent. |
| Tests | Download engine has unit tests for anime, bencode, HLS, resume integrity, search quality, speed and torrent metadata | Baseline execution has not been run in this remote audit. |

## Priority findings
1. Android cloud status is hard-coded offline.
2. Android folder selection is explicitly unsupported.
3. OmniSave currently obtains a guest token from an undocumented service, calls undocumented search/detail/download endpoints, and returns remote download URLs. The Python backend also proxies a caller-supplied URL without a strict host allowlist. This is outside the plan's authorization boundary and must not be expanded.
4. The Android and desktop clients do not share a complete saved-link contract.
5. Existing tests are present but have not yet been executed in a build environment.

## Audit limitations
- This is a static GitHub source audit; no device, Android emulator, desktop runtime, or backend service was available for end-to-end execution.
- No secrets were read. The GitHub connector does not expose Actions secret values.
- No APK was built, no release was created, and no changes were made to `main`.

## Phase 0 exit
The architecture and high-priority gaps are now identified. Implementation can proceed on the isolated working branch, beginning with the safe OmniSave saved-link foundation and preserving external-link-only behavior for sources without documented authorization.

## Phase 1 implementation status — OmniSave

Implementation is in progress on the isolated working branch.

### Implemented
- Added a desktop saved-link store with local JSON persistence, CRUD routes, URL validation, normalized duplicate detection, provider recognition, and title/episode notes.
- Added an Android saved-link store backed by SharedPreferences and matching list/create/update/delete API routes.
- Added Android and desktop OmniSave screens with source filters, search, add/edit/delete actions, external opening, and explicit external-only status.
- Added source recognition while entering a link on both clients.
- Disabled the undocumented provider token/search/detail/download adapter in the Android source layer and the separate Dart engine.
- Removed legacy desktop CDN-proxy handling and provider-derived download/subtitle options from the desktop download modal.
- Legacy provider-options endpoints now return an explicit disabled response.
- Added Python unittest coverage and Flutter tests for saved-link validation and CRUD.
- Added a test-only GitHub Actions workflow for backend tests and Android static analysis/unit tests. It contains no APK build or release steps.
- Synced the latest player and trailer source files from main into the working branch so the in-progress branch retains those recent user changes.

### Verification still required
- The new Python and Flutter tests have been authored but have not yet executed successfully in this environment.
- No Android APK build or release has been triggered for this implementation work.
- The Android and desktop interfaces still need runtime/device testing, especially external-link opening and persistence after app restart.

### Branch and release controls
- All implementation changes remain on `implementation/phase-0-audit-phase-1-omnisave`; `main` has not been modified by this work.
- The branch has not been merged or released.
- The APK workflow on the working branch is manual-dispatch only. The older failed push-triggered run predates that workflow change and is not a successful APK artifact.
- Phase 1 must not be marked fully verified until the test workflow and runtime checks pass.
