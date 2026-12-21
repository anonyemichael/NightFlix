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
| Android folder selection/export | Implemented with Android Storage Access Framework: folder picker, persisted URI grant, export through `ContentResolver`, and source-path/video validation | Dart method-channel tests cover the bridge; native export still needs physical-device verification, including provider-specific SAF behavior and interrupted copies. |
| Desktop cloud seedbox | Partially implemented against configured URL; status and enqueue paths exist | Auth, ownership, idempotency, timeout and secret handling need verification. |
| Library/history | My List exists; player resume uses local preferences | A unified saved-links/history model and episode-specific progress need verification. |
| Android/desktop parity | Partial | Android and Python expose different route behavior; OmniSave and cloud status are not equivalent. |
| Tests | Download engine has unit tests for anime, bencode, HLS, resume integrity, search quality, speed and torrent metadata | Baseline execution has not been run in this remote audit. |

## Priority findings
1. Android cloud status is deliberately reported as not configured until an authenticated backend and per-user job-ownership contract exist.
2. The legacy generic OmniSave adapter and caller-supplied download proxy remain separate legacy code paths and have not been extended. The new provider scraper is host-allowlisted and metadata-only; it must not be treated as a stream resolver.
3. The Android and desktop clients do not share a complete saved-link contract.
4. Android SAF export is implemented in code but still requires physical-device verification; mocked method-channel tests do not prove OEM document-provider behavior.
5. Cross-device library/watch-progress synchronization, full parity, and broader security/end-to-end coverage remain incomplete.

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

## Follow-up verification — 2026-12-18

- Android export-folder selection is implemented through `ACTION_OPEN_DOCUMENT_TREE`, persisted URI permission, and `ContentResolver` document creation/copy. The export path is restricted to completed video files within the NightFlix download directory.
- Downloads screen polling now responds to both the `enabled` and `active` flags and suppresses overlapping refresh requests. Regression tests were added for enable/disable transitions and slow requests.
- The full quality workflow passed on commit `f706e38c0be6adfa8a3c96df910cb69f413d9392` (Python backend tests, desktop frontend build, Android analysis/unit tests/native Kotlin compilation, and download-engine tests).
- The follow-up workflow for the polling changes is running on commit `77ad243df1db1305ddd0736106750a77e8ef0fbe`; its result must be checked before those changes are marked verified.
- No APK build, merge, or release was triggered.

## Phase 1 follow-up — Supabase-only cloud-sync foundation (2026-12-18)

- Added the stable Flutter Supabase client dependency (`supabase_flutter: ^2.18.5`); no Firebase packages or configuration were added.
- Added `lib/backend/omnisave_cloud_sync.dart`, a user-scoped merge service that requires an authenticated Supabase user, reads only that user's rows, resolves matching IDs by newest `updatedAt`, and preserves deletion tombstones.
- Updated OmniSave local records to carry `updatedAt` and `deletedAt`; delete now records a tombstone rather than permanently removing the row. Tombstones are hidden from the visible list but retained locally.
- Added `supabase/omnisave_schema.sql` with a per-user table, RLS policies, authenticated-only grants, and field constraints. This was initially a deployment script and was not applied to the unrelated project.
- Added `NIGHTFLIX_OMNISAVE_SUPABASE_SETUP.md` documenting isolation, runtime configuration, security, and remaining integration.
- Initial account inspection found one existing project, which contains KCM and VitaNet structures. That existing project was not modified, paused, or repurposed.
- At the time of the initial implementation, no NightFlix project URL/key was configured. The cloud-sync code was not yet live-verified.
- No APK, release, merge, or change to `main`.

### Phase 1 integration update — 2026-12-18

- Added NightFlix-specific runtime configuration via `NIGHTFLIX_SUPABASE_URL` and `NIGHTFLIX_SUPABASE_PUBLISHABLE_KEY`. Supabase initialization is skipped unless both are provided; initialization failure does not stop the app.
- Added OmniSave account dialog with email/password sign-up and sign-in, plus a manual cloud-sync action in the OmniSave app bar.
- Sync merges the local and account-owned cloud snapshots, deduplicates matching normalized URLs, uses the newest update timestamp, and sends the authenticated user's ID with each upsert.
- Local deletion persists a timestamped tombstone; the list hides tombstones, while a later save of the same URL is allowed.
- Added a widget test for tombstone persistence.
- The earlier statement that no separate project was available is superseded by the project provisioning record below.
- CI for the latest project integration changes must be checked before claiming tests pass.

### NightFlix Supabase project provisioned — 2026-12-18

- Created a separate Supabase project named `NightFlix` in the existing Free organization; quoted project cost was $0/month.
- Project ref: `omohksrscdnxhdloalbg`; region: `eu-west-1`; status verified `ACTIVE_HEALTHY`.
- Project URL: `https://omohksrscdnxhdloalbg.supabase.co`.
- The existing KCM/VitaNet project was not modified.
- Applied migration `create_omnisave_links` to the new NightFlix project.
- Verified `public.omnisave_links` exists with RLS enabled, owner-scoped SELECT/INSERT/UPDATE/DELETE policies, authenticated-only grants, expected composite primary key, and Auth user foreign key.
- Verified the migration is recorded and the table currently contains zero rows.
- The project's publishable key was retrieved for client configuration. No service-role/secret key was retrieved or exposed.
- Remaining: configure the project URL and publishable key for the app build, then verify Auth, real CRUD sync, RLS isolation, offline/retry behavior, and CI.
- No APK, release, merge, or change to `main`.


### Client configuration and static-analysis repair — 2026-12-18

- Added the dedicated NightFlix project URL and client-safe publishable key as defaults in `omnisave_cloud_config.dart`; optional dart-defines can override them. No service-role key is used.
- Corrected a duplicated trailing Dart fragment in `provider_registry.dart` that caused the Android analyzer to fail. A new quality workflow was queued for commit `f7359061e8b51e086ba7350c69669d1e51dd7d15`; the result was still pending at the time of this audit update.
- The earlier run `50277025774` failed in Android static analysis because of the malformed provider registry source; Python backend tests, download-engine tests, and desktop frontend build passed. Do not treat that earlier run as a passing result.
- Auth sign-in/sign-up, actual cloud CRUD, multi-account RLS isolation, and offline synchronization still require runtime verification.


## Phase 1 verification update — 2026-12-18

- Confirmed two NightFlix Supabase Auth users exist and both have confirmed email timestamps.
- Database-level RLS probes used the `authenticated` role with each test user's JWT subject claim.
- A database-role probe was attempted, but the connector did not return the result sets needed to certify each owner/cross-account operation. Do not count the attempted probe as a passed RLS test.
- A separate cleanup check confirmed zero temporary RLS test rows remained. The policies and grants themselves were independently inspected and match the intended owner-only rules.
- Tightened table grants so `anon` has no privileges and `authenticated` has only SELECT, INSERT, UPDATE, DELETE.
- Latest Supabase security scan returned no findings.
- GitHub Actions run `50287092411` passed all four jobs: Android analysis/unit tests/native Kotlin compilation (no APK), desktop frontend build, Python backend tests, and download-engine tests.
- Important limit: these are database-level authorization tests, not live email/password sign-in or Flutter HTTP sync tests. The app's Auth dialog and cloud-sync path still require runtime verification on an Android app session.
- No APK, release, merge, or change to `main`.


## Implementation and final verification policy — 2026-12-18

- Physical-device verification is deliberately deferred until every implementation phase is complete. It is not a blocker for code changes, backend work, automated tests, static analysis, or CI.
- During implementation, run the available automated tests, static analysis, desktop builds, and native Android compilation checks. Native Android compilation checks must not produce an APK.
- Do not build an APK, create a release, merge the working branch, or modify `main` unless the user explicitly asks.
- The user will perform physical-device installation and interaction testing only in the final verification stage, after implementation is complete.
- Phase 1 is implementation-complete at code/database level. Live app sign-in and cloud-sync behavior remain in the final device-verification checklist; they do not hold up subsequent implementation.

## Phase 2 progress — provider integration foundation (2026-12-18)

### Implemented on the working branch
- Mirrored the provider metadata capability in the Python desktop and Dart Android registries. HiAnime and NetNaija now advertise only `save_link`, `open_external`, and `page_metadata`; generic external links do not receive the metadata capability.
- Added a metadata-only fetcher to both clients:
  - HTTPS-only allowlisting for configured provider hosts and their subdomains.
  - Provider `robots.txt` checks; requests fail closed if the policy cannot be verified or disallows the page.
  - Bounded response sizes and request timeouts.
  - HTML content-type validation.
  - Redirects are not followed.
  - Returns only title, description, and a safe HTTPS poster URL.
- Added matching `GET /api/providers/metadata?url=...` routes to the desktop FastAPI backend and Android loopback backend.
- Added matching metadata-preview actions to desktop and Android OmniSave. Either can prefill an empty title; the user-submitted URL remains unchanged.
- Aligned desktop and Android OmniSave URL canonicalization for default HTTP/HTTPS ports and URL fragments.
- Desktop saved-link edits now refresh `updatedAt`, matching the Android record contract.
- Added Python and Dart unit tests for metadata parsing, host allowlisting, robots rules, unsafe URL rejection, external-provider capability boundaries, URL canonicalization, and edit timestamps.

### Explicitly not implemented
- Provider catalog search, source selection, provider playback handoff, and provider-authorized downloads remain disabled. No media manifests, player iframes, stream URLs, or download URLs are inspected or extracted.
- The legacy generic OmniSave resolver and download proxy remain separate existing code paths and were not expanded.
- Live provider-page access and provider robots policies have not been verified; metadata fetch behavior is not yet certified against the live sites.

### Audit correction
- Earlier Phase 1 notes referred to a `provider_metadata_scraper.py` file and JSON-LD extraction. Those details do not describe the current branch. The current implementation is `web/backend/provider_metadata.py` plus Android `lib/backend/provider_metadata.dart`; it parses title and Open Graph/Twitter/description metadata only, and does not claim JSON-LD support.

### Phase 2 closeout — provider registry and metadata integrations

- Phase 2 implementation is complete for the approved metadata-only provider scope.
- Android and desktop expose matching provider registries and provider metadata endpoints.
- OmniSave metadata preview is available on both platforms and can prefill an empty title.
- Provider recognition, URL canonicalization, robots policy handling, bounded fetches, error responses, and metadata parsing have automated coverage.
- Added a cross-platform registry contract test so provider IDs, homepages, active capabilities, and planned capabilities cannot silently drift between Android and desktop.
- HiAnime and NetNaija remain metadata-only: catalog search, source selection, playback handoff, and provider-authorized downloads remain disabled. This is intentional; do not label these providers as active playback/download sources.
- Full quality workflow run `50295411429` passed all four jobs, including Android analysis/unit tests/native Kotlin compilation (no APK), desktop build, Python backend tests, and download-engine tests. The additional registry-parity test was added afterward; its corrected workflow run is queued behind the previous runner job and must be checked before claiming that new test passed.
- No live provider-page access or robots-policy result is claimed.
- No APK build, release, merge, or change to `main`.



## Authorised provider media framework — 2026-12-18

- Added `movie_app_android/lib/backend/provider_media_integration.dart` as a provider-adapter contract for documented/official APIs. Adapters expose catalog search and resolve a selected item to a direct media endpoint; the framework does not scrape provider pages or discover hidden stream URLs.
- Added explicit adapter registration, search, resolution, provider-ID consistency checks, and a rights-confirmation gate before a source can be prepared.
- Added a playback handoff to the existing `NativePlayerPage` / media_kit player.
- Added an authorised direct-download handoff to the existing `DirectTransferManager`, which retains its own public-host validation and download-directory handling.
- Direct endpoints must use public HTTPS, have no embedded credentials, and avoid private/local hosts and non-standard ports.
- Added unit tests for adapter registration/search/resolve, missing adapters, rights confirmation, endpoint validation, and rejection of private/local URLs.
- HiAnime and NetNaija remain metadata/external-link only. No adapter is registered for either provider, and neither provider is marked playback- or download-enabled. Their connection requires a documented official API or other explicit provider-authorised integration contract.
- This is the reusable integration framework, not a completed connection to either named provider. Automated CI and app-level playback/download verification remain pending. No APK, release, merge, or change to `main`.
