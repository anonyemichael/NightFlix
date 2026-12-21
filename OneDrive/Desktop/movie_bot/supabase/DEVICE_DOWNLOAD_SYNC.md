# NightFlix device download sync

NightFlix uses the Android device for media transfers. Supabase stores account-owned job metadata and progress only; it does not fetch, proxy, or store media files.

## Components

- Flutter's existing direct transfer manager performs the local HTTP transfer.
- `cloud-seedbox` authenticates the signed-in user and creates/updates that user's job record.
- `cloud_seedbox_jobs` is protected by RLS and stores a SHA-256 source fingerprint plus the approved source hostname, never the full source URL.
- Local transfers continue when Supabase is unavailable; cloud history sync is best-effort.

## Approved source domains

Before cloud history sync can create jobs, set the Supabase Edge Function secret:

```text
NIGHTFLIX_ALLOWED_HOSTS=media.example.org,cdn.example.org
```

Replace the examples with exact HTTPS hostnames for media sources the project owns or is explicitly authorised to use. Do not use wildcards. The function rejects unlisted hosts, non-HTTPS URLs, credentials in URLs, custom ports, IP literals, and local/private hostnames.

Set secrets in Supabase Dashboard → Edge Functions → Secrets. Never put a service-role key in Flutter or GitHub source.

## Job lifecycle

- `queued`: local task created.
- `downloading`: transfer is active.
- `paused`: user paused the transfer.
- `completed`: local engine validated the completed file and reported byte totals.
- `failed`: local transfer failed.
- `cancelled`: user cancelled the local task.

The device owns the actual transfer. Supabase is not an always-on worker and cannot continue a transfer while the device is offline or its app process is stopped.

## Validation still required

Run Flutter analysis and tests from `movie_app_android`, then test a direct HTTPS media URL on a physical Android device. Verify background notification behaviour, process restart/resume, offline operation, progress sync, pause/resume, cancellation, and account isolation before calling this complete.
