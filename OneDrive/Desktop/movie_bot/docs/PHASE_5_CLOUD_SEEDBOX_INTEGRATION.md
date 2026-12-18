# Phase 5 — Cloud Seedbox integration

## Fresh audit findings

The desktop Python backend contains a legacy cloud-seedbox client in `web/backend/api.py`:

- Server-side configuration is read from `CLOUD_SEEDBOX_URL`.
- Health status is read from the configured service root.
- Existing remote status lookup uses `GET /api/cloud/status`.
- Existing job submission uses `POST /api/cloud/enqueue`.
- The desktop client has a timeout/circuit-breaker fallback to local aria2.

The Android app runs a separate Dart `LocalBackend` in `movie_app_android/lib/backend/server.dart`. It does not call the Python backend and currently has no Cloud Seedbox route or authenticated cloud-job client.

## Security and contract gaps

The legacy desktop client does not establish the Phase 5 acceptance requirements:

1. The remote status and enqueue calls shown in the repository do not demonstrate an authenticated user session.
2. The repository does not contain a documented remote API contract for listing, retrieving or cancelling a cloud job.
3. The legacy integration does not demonstrate per-user ownership checks.
4. No remote idempotency-key contract is present.
5. No server-side credential-storage or redaction contract for Android is present.
6. The configured quick-tunnel URL can change after a tunnel restart; it is not a stable service endpoint.

The existing desktop integration is therefore not safe to expose as an authenticated multi-user Android feature. Do not place a seedbox token or provider secret in the Flutter app, compile-time defines, client preferences, or API responses.

## Required authenticated service contract

Before enabling cloud jobs for Android, the remote backend must provide:

- An authenticated health/status response.
- Create-job with a client idempotency key.
- Get-job and list-jobs scoped to the authenticated user.
- Cancel-job scoped to the authenticated user.
- Stable normalized states: queued, preparing, running, completed, failed, cancelled.
- Server-side credential storage and redacted errors.
- Ownership validation on every job operation.
- A documented retry/polling policy and quota/error responses.

The Android client should authenticate to a backend that validates the user's session. That backend—not the mobile client—must hold the seedbox credential and call the remote service.

## Status

- [x] Audited the desktop source of truth and the Android backend call path.
- [x] Identified the existing legacy health and enqueue routes.
- [x] Recorded the missing authenticated CRUD, ownership and idempotency contract.
- [ ] Implement authenticated cloud backend endpoints.
- [ ] Add per-user cloud-job persistence and ownership tests.
- [ ] Add the Android authenticated status/job client and UI states.
- [ ] Verify real configured-service status and cloud-job lifecycle.

Phase 5 is **not complete**. The missing remote API and authentication contract cannot safely be invented from the current repository. The legacy desktop status/enqueue path remains available as-is and is not represented as a secure Android integration.
