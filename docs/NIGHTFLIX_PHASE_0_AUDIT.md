# NightFlix Phase 0 — Repository Audit

**Repository:** `anonyemichael/NightFlix`  
**Working branch:** `implementation/phase-0-audit-phase-1-omnisave`  
**Audit date:** 2026-12-17  
**Purpose:** Record the live branch architecture and defects before further integration. This is an audit, not a release sign-off.

## 1. Repository architecture confirmed

| Area | Current location | Confirmed responsibilities |
|---|---|---|
| Android app | `OneDrive/Desktop/movie_bot/movie_app_android/` | Flutter navigation, screens, local HTTP API, native media_kit player, download controls and local persistence |
| Android source client | `lib/backend/sources.dart` | TMDB, Cinemeta, AniList, Torrentio discovery, Nyaa RSS and existing OmniSave/MovieBox API calls |
| Android local API | `lib/backend/server.dart` | Routes catalog, metadata, torrent search, download queue, stream preparation, OmniSave options and settings |
| Python desktop backend | `OneDrive/Desktop/movie_bot/web/backend/api.py` | FastAPI, Aria2, Torrentio, Nyaa/Senpwai, local streaming, cloud-seedbox client, TMDB/Cinemeta and OmniSave endpoints |
| React desktop UI | `OneDrive/Desktop/movie_bot/web/frontend/src/` | Main application, existing OmniSave options panel, downloads UI and web player |
| Download engine | `OneDrive/Desktop/movie_bot/movie_download_engine/` | Separate Dart package with its own test suite |
| Android workflow | `.github/workflows/build-android-apk.yml` | Build/release workflow; not invoked during this audit |

## 2. Confirmed call paths

### Android
- `GET /api/catalog` → `Sources.catalog` → TMDB/Cinemeta catalogue.
- `GET /api/anime/catalog` → `Sources.animeCatalog` → AniList.
- `GET /api/searchMovie` → `_searchMovie` → movie/series source methods.
- `GET /api/searchAnime` → `Sources.animeTorrents`.
- `GET /api/episodeSources` → `Sources.episodeTorrents`.
- `GET /api/omnisave/options` → `Sources.omniOptions` → existing OmniSave API client.
- `GET/POST /api/prepare_stream` → local torrent/stream preparation → native player handoff.
- Native playback uses `media_kit` / `media_kit_video`.

### Desktop
- FastAPI owns catalogue, metadata, torrent discovery, download queue, local stream, cloud-seedbox and OmniSave endpoints.
- React `App.jsx` requests `/omnisave/options` as part of the title/source flow.
- React `api.js` discovers the active local backend port or uses the configured hosted URL.
- The provider registry is now mounted into FastAPI at `GET /api/providers`. The metadata-only provider scraper and `/api/providers/metadata` endpoint have been removed.

## 3. Feature matrix at audit time

| Workstream | State | Evidence / gap |
|---|---|---|
| Existing TMDB/Cinemeta discovery | Partially implemented | Desktop Python backend retains server-side TMDB env-key support; Android no longer embeds the key and currently falls back to Cinemeta until a server-side metadata proxy is configured |
| Anime discovery | Implemented | AniList catalogue/meta and Nyaa/Senpwai discovery paths exist |
| Torrentio source discovery | Implemented | Android and desktop Torrentio call paths exist |
| Existing OmniSave options | Partially implemented | Android and desktop query the existing OmniSave API; this is not the same as a saved-link library |
| Provider registry | Partially implemented, now connected | Registry endpoint mounted; canonical homepages and save/open capabilities are recorded |
| HiAnime / NetNaija saved-link handling | Implemented locally on Android and desktop | Both clients persist, edit, delete, de-duplicate, search/filter and open links plus canonical provider homepages; record fields align (`id`, URL/normalized URL, provider identity/homepage, host, title, notes, created time, status). Stores remain device-local, not synced. |
| HiAnime / NetNaija direct provider playback | Not implemented | No verified documented/authorized provider API has been established; no stream extraction is implemented |
| Android player | Implemented with a repaired fallback | media_kit player lifecycle exists; fallback now uses supported VideoControllerConfiguration rather than Player.setProperty |
| Android download queue | Implemented | Local transfer/torrent queue and controls exist; interruption/resume behavior still needs dedicated tests |
| Cloud Seedbox on Android | Blocked by missing authenticated cloud-job backend | Android reports `not_configured` honestly. The current desktop code calls the VPS directly and has no user auth/ownership contract; an unauthenticated Android-to-VPS client was removed rather than shipped. |
| Cloud Seedbox on desktop | Partially implemented | Python backend has configured URL, status probe, queue handoff and circuit breaker; auth/ownership and job lifecycle need audit |
| Android storage export | Implemented in code; CI/device verification pending | SAF folder picker stores a persisted tree permission; completed local video files can be copied to the chosen export folder. Active torrent/HTTP download location remains app-managed Download/NightFlix. |
| Library / My List | Implemented locally | SharedPreferences-based My List exists; OmniSave links are stored separately |
| Cross-client saved-link sync | Not implemented | Android SharedPreferences and desktop backend JSON store are separate local stores; no authenticated shared account service is configured |
| Security / privacy review | In progress | Saved-link desktop API now rejects non-loopback callers because its JSON store is device-local; authenticated cloud ownership and broader endpoint review remain |

## 4. Corrections made during the audit

1. Removed the malformed duplicate details-screen code and restored the intact details screen.
2. Restored the trailer preview as a separate widget, then reconnected it to title details.
3. Replaced the invalid `Player.setProperty` software-decoder fallback with the documented media_kit `VideoControllerConfiguration` API.
4. Added an Android OmniSave screen with persistent local saved links, source recognition, duplicate detection, edit/delete and external opening.
5. Added matching desktop saved-link CRUD endpoints backed by an atomic local JSON store and a desktop OmniSave page.
6. Removed the metadata-only provider scraper, its API endpoint and its scraper-only tests.
7. Added provider-recognition, URL-normalization, URL-validation and saved-link persistence tests for canonical HiAnime and NetNaija homepages.
8. Added canonical homepage URLs and active `save_link` / `open_external` capabilities to the provider registry.
9. Mounted the provider registry router in the desktop FastAPI application.
10. Fixed Python test discovery/import configuration and added registry/store test suites.
11. Corrected the Android Cloud Seedbox endpoint to report `not_configured` rather than falsely claiming the service is offline.
12. Restricted the desktop device-local saved-links API to loopback clients so a hosted backend cannot expose one shared JSON file to remote users.
13. Added Android player lifecycle handling to save progress on background transitions and pause playback when the app is paused.
14. Added Android SAF export-folder selection, persisted URI permission, completed-video export guarded to the NightFlix download directory, and Flutter method-channel contract tests.
15. Hardened Android direct-download URL, filename and request-header validation.
16. Added HLS retry behaviour: failed HLS downloads restart from the beginning because this engine does not yet persist per-segment checkpoints; an integration test verifies retry and output integrity.
17. Hardened Dart direct-transfer URL handling against credentialed URLs, private literal and DNS-resolved hosts, and added collision-safe filenames so new transfers do not overwrite existing library files.
18. Replaced a timing-sensitive throughput ordering assertion with payload-integrity checks; shared CI runner speed is reported rather than treated as a deterministic guarantee.
19. Added CI checks for Python backend tests, Android analysis/tests, download-engine tests and desktop frontend build. Removed the duplicate quality workflow.
20. Added native Kotlin compilation to quality CI without building an APK.
21. Re-audited Cloud Seedbox against the approved Phase 5 security requirements. The existing desktop implementation calls the VPS directly without user authentication, per-user ownership, idempotent job submission or create/get/list/cancel contracts. An initial direct Android client was removed; Android now reports `not_configured` with an authenticated-backend-required reason instead of exposing a VPS endpoint to the mobile client.
22. Hardened player progress persistence so a newer position arriving during an active preference write is queued and flushed; completed playback clears progress without later writes recreating it.
23. Added a ten-second Android library scan cache with in-flight scan coalescing to avoid recursively walking the download folder on every three-second downloads poll.
24. Added app-private persistence for direct-download task descriptors, restoration of completed tasks, automatic HTTP range checkpoint recovery after restart, and clean HLS restart where segment checkpoints do not exist. The backend restores these tasks asynchronously after binding its local API.
25. Added retry of failed HLS tasks after restoration, revalidation of the source host before retry, cancellation wait/cleanup, and `.partial` renaming so interrupted HLS output is not misclassified as a completed library video.
26. Removed `TMDB_API_KEY` from Android build-time Dart defines so it is not embedded in the APK. Android currently uses its Cinemeta fallback; a server-side metadata proxy is still required to restore TMDB-powered Android search/details without exposing the key.
27. Capped the Android decoded-image cache at 160 entries / 64 MiB to reduce peak memory use on lower-memory devices.
28. Added a stable optional media/episode progress ID, changed fallback progress identity to normalized title rather than source URL, and migrated legacy source-specific resume records.

## 5. Provider boundary

Canonical provider entry points:
- HiAnime: `https://hianime123.me/`
- NetNaija: `https://netnaijafilm.run/`

The submitted URL is stored separately from the provider homepage. Current implemented actions are saving, editing, deleting, recognizing and opening a saved link. Search, stream extraction, playback handoff and downloads are not advertised as active capabilities. The plan requires documented authorization and permitted content before enabling deeper provider adapters.

## 6. Verification

The GitHub Actions run for commit `af187472` passed all four jobs: Python backend tests, Android static analysis and Flutter tests (12 passed), download-engine tests, and desktop production build. The subsequent loopback-boundary test change has passed Python backend tests; Android, download-engine and desktop checks for that newest commit are still running. Earlier runs exposed a widget-test viewport assumption; the corrected test now scrolls to the record before asserting visibility.

No APK was built. No merge or GitHub release was performed.

## 7. Remaining phase gates

1. Phase 1 local saved-link flows and schema parity are implemented; verify on physical Android/desktop. Cross-client sync remains separate work requiring an authenticated account/ownership path.
2. Finish Phase 2: add only documented and authorized provider adapters; keep unverified capabilities disabled.
3. Implement an authenticated server-side Cloud Job Service with per-user ownership, create/get/list/cancel, idempotency, redacted errors and server-side `CLOUD_SEEDBOX_URL`; then connect Android through that authenticated API and verify live jobs.
4. Verify the new Android SAF export workflow on physical Android; changing the active download directory through SAF remains separate because libtorrent requires a filesystem path.
5. Finish player lifecycle and episode-progress regression tests; validate active HTTP checkpoint recovery and torrent recovery across physical app-process restarts. Completed direct-task restoration and HLS restart semantics now have automated coverage.
6. Add a server-side metadata proxy endpoint for Android and route TMDB search/details through it; keep `TMDB_API_KEY` only in server environment and verify it is absent from client bundles.
7. Complete discovery/library parity, performance, security and manual device tests.
8. Build an APK only after explicit owner authorization.
