# Phase 7 — Discovery, metadata and media matching

## Implemented

- [x] Preserve AniList-backed anime catalogue, seasonal browsing, filters and pagination.
- [x] Preserve Cinemeta fallback for movie and series discovery when the premium metadata provider is unavailable.
- [x] Add a dedicated Supabase Edge Function for TMDB metadata requests.
- [x] Keep the TMDB API key server-side in the `TMDB_API_KEY` Edge Function secret; never compile it into the Android APK.
- [x] Restrict the proxy to supported read-only catalogue, search, title-detail and TV-season endpoints.
- [x] Restrict query parameters, page bounds and adult-content search to `include_adult=false`.
- [x] Filter adult-marked titles from provider result lists and block adult-marked detail records.
- [x] Validate the public Supabase publishable key at the proxy boundary.
- [x] Connect Flutter TMDB trending, title search, details and season requests to the Supabase function.
- [x] Add a cached metadata-provider health check and report real provider readiness in the app health endpoint.
- [x] Preserve existing Cinemeta/AniList fallbacks when Supabase or TMDB is unavailable.

## Supabase deployment

- Function: `nightflix-metadata`
- Project: `omohksrscdnxhdloalbg`
- Deployed version: 3
- JWT gateway verification: disabled; the function validates the project's public publishable key itself. This endpoint only exposes read-only public catalogue metadata and does not access user data.
- Required Edge Function secret: `TMDB_API_KEY`

Add `TMDB_API_KEY` under Supabase Dashboard → Edge Functions → Secrets for the NightFlix project. The app will report TMDB as unavailable and continue using Cinemeta/AniList until this secret exists.

## Verification

- [x] Edge Function deployed and active.
- [x] Flutter app connected to the Edge Function.
- [x] Provider readiness is checked instead of hard-coded false.
- [ ] Confirm `TMDB_API_KEY` is configured in Supabase and health returns `configured: true`.
- [ ] Flutter analysis and tests pass on the updated branch.
- [ ] Android APK build passes on the updated branch.
- [ ] Validate movie search, series search, trending, detail metadata and TV season data on a physical device.

## Scope

This phase implements catalogue discovery and descriptive metadata only. It does not discover or resolve playback URLs. TMDB metadata is not a media licence or a playback source.
