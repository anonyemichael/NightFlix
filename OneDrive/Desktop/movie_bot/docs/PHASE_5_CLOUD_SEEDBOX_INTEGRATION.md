# Phase 5 — Cloud Seedbox integration

## Supabase project selected

The existing Supabase project named **NightFlix** is active and healthy in `eu-west-1`. It already hosts the OmniSave table, so Phase 5 reuses this project rather than creating another project.

## Implemented Supabase foundation

- Created `public.cloud_seedbox_jobs` in the NightFlix Supabase database.
- Added per-user job ownership, client request idempotency, source fingerprint deduplication, normalized status/progress fields, remote job ID, and sanitized error fields.
- Enabled RLS. Authenticated users can only select rows where `user_id = auth.uid()`; direct client mutations are revoked.
- Added authenticated Edge Function `cloud-seedbox`, deployed with JWT verification enabled (version 2).
- Added authenticated operations for listing and retrieving a user's jobs.
- Added a refresh operation that calls the known legacy Oracle status endpoint from the server-side function, not from the APK.
- Job creation is deliberately disabled (HTTP 501) until the source can be verified as authorized and the Oracle VPS validates the shared-secret header.
- Added explicit cancellation response: HTTP 501 until the Seedbox service implements a documented cancellation endpoint.
- Added Flutter service wrapper `CloudSeedboxClient` using the existing `supabase_flutter` dependency. It requires an active Supabase Auth session and does not expose the source locator or server secrets.

## Remote service authentication gate

The Edge Function sends `X-NightFlix-Token` using the server-side secret `CLOUD_SEEDBOX_SHARED_SECRET` and requires `CLOUD_SEEDBOX_URL`. Neither secret is in the Flutter app or repository.

**Important:** the current Oracle service code is not present in this repository, and the legacy Python client shows no proof that the VPS validates this header. Do not set the production shared secret or enable real dispatch until the VPS API has been updated to reject requests without the matching token. The Edge Function currently returns `seedbox_not_configured` when the required secrets are absent.

The legacy API contract currently established by the desktop client is:
- `POST /api/cloud/enqueue` with `{ "magnet": "...", "title": "..." }`
- `GET /api/cloud/status?name=...&id=...`
- `GET /` for the health response

No documented remote cancellation route is present. No remote job-list endpoint is present, so the Supabase job ledger is the user's list.

## Current limits

- The Supabase schema and Edge Function are deployed; the Flutter read/status service wrapper is committed.
- Real Seedbox dispatch is disabled until the source authorization and VPS shared-secret checks are implemented and verified.
- Status refresh remains gated on the VPS accepting and validating the shared-secret header.
- Remote cancellation remains unsupported until the VPS exposes a documented cancel endpoint.
- The Android Downloads UI has not yet been wired to this service.
- Automated CI and authenticated end-to-end tests are still required.

## Status

- [x] Audited the desktop source of truth and the Android backend call path.
- [x] Identified the existing legacy health and enqueue routes.
- [x] Recorded the missing authenticated CRUD, ownership and idempotency contract.
- [ ] Implement authenticated cloud backend endpoints.
- [ ] Add per-user cloud-job persistence and ownership tests.
- [ ] Add the Android authenticated status/job client and UI states.
- [ ] Verify real configured-service status and cloud-job lifecycle.

Phase 5 is **not complete**. The missing remote API and authentication contract cannot safely be invented from the current repository. The legacy desktop status/enqueue path remains available as-is and is not represented as a secure Android integration.
