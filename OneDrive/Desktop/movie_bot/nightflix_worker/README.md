# NightFlix Render Worker

Dedicated background worker for NightFlix. It uses the existing NightFlix Supabase project for job state and does not create a second database or VPS.

## Environment

- `SUPABASE_URL`: existing NightFlix Supabase project URL.
- `SUPABASE_SERVICE_ROLE_KEY`: server-only Supabase secret. Never place this in Flutter or commit it.
- `NIGHTFLIX_ALLOWED_HOSTS`: comma-separated hostnames for providers NightFlix is authorized to retrieve media from.
- `MAX_DOWNLOAD_BYTES`: future transfer cap; defaults to 500 MiB.

## Current behavior

The process starts independently and polls the existing cloud job table. It uses an atomic status transition to avoid duplicate claims. It fails closed: without an explicit host allowlist, it does not process jobs; with an allowlist, it rejects non-HTTPS or non-allowlisted sources and does not download until a provider-specific authorization and storage adapter is implemented.

No scraping, torrent/magnet handling, authentication bypass, or arbitrary URL fetching is implemented.

## Deployment

The repository-root `render.yaml` defines a separate paid Render Background Worker named `nightflix-worker`. Creating the Blueprint only plans the service; applying the plan requires explicit approval in Render.
