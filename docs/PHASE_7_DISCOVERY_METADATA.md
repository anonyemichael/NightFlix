# Phase 7 — Discovery, metadata and media matching

## Implemented

- [x] Preserve AniList-backed anime catalogue, seasonal browsing, filters and pagination.
- [x] Preserve Cinemeta fallback for movie and series discovery when TMDB is unavailable.
- [x] Call TMDB v3 directly from Flutter for trending, search, title details and TV seasons.
- [x] Inject the TMDB key into the Android build from the GitHub Actions `TMDB_API_KEY` secret using `--dart-define`; the key is not committed to source control.
- [x] Remove the Flutter dependency on the Supabase metadata Edge Function and remove the obsolete Supabase-secret sync workflow.
- [x] Keep adult search disabled and filter adult-marked records from result lists; block adult-marked title details.
- [x] Preserve existing Cinemeta/AniList fallbacks when TMDB is unavailable.

## Build configuration

- GitHub Actions secret: `TMDB_API_KEY`
- Flutter compile-time setting: `TMDB_API_KEY`
- Android build: `flutter build apk --debug --dart-define=TMDB_API_KEY="$TMDB_API_KEY"`

The TMDB key is embedded in the compiled app. This is convenient for a client-only integration, but it is not secret once the APK is distributed and can be extracted. Restrict and monitor the key in TMDB settings. Do not commit the key to the repository.

The previously deployed `nightflix-metadata` Supabase Edge Function is no longer called by the Flutter metadata client.

## Verification

- [x] Flutter metadata client changed to direct TMDB v3 requests.
- [x] Android build workflow reads the existing GitHub Actions secret and injects it at build time.
- [x] Obsolete Supabase secret-sync workflow removed.
- [ ] Flutter analysis and tests pass on the updated branch.
- [ ] Android APK build passes on the updated branch.
- [ ] Validate movie search, series search, trending, detail metadata and TV season data on a physical device.

## Scope

This phase implements catalogue discovery and descriptive metadata only. It does not discover or resolve playback URLs. TMDB metadata is not a media licence or a playback source.
