# Phase 4 — Download engine and queue

## Implemented architecture

NightFlix has three transfer paths. They remain separate transfer implementations behind the shared Downloads screen:

- **Direct HTTP:** `DirectTransferManager` coordinates the `HttpRangeDownloadEngine` from the local Dart package.
- **HLS:** `DirectTransferManager` coordinates the HLS segment engine. HLS retry restarts the playlist because segment-level checkpoints are not currently supported.
- **Torrent:** the Android sandbox delegates to the existing aria2 engine and its persistent session. The desktop backend also uses aria2.

## Phase 4 work completed in this pass

- Added a bounded direct-transfer scheduler. The default is two concurrent direct jobs; callers may configure one to four.
- Restored direct jobs enter the scheduler rather than bypassing the concurrency limit.
- Duplicate active or completed direct URLs reuse the existing job ID instead of creating another destination file.
- Added completed-file checks before a direct HTTP or HLS task is marked complete. HTTP output must exist, be non-empty and match the probed content length when known; HLS output must exist and be non-empty.
- Added elapsed-time information to direct-job records.
- Added configurable HTTP retry/backoff (default: two retries with exponential delay) and a visible retrying state.
- Queued direct tasks can be paused before a worker is assigned and resumed later.
- Added tests for URL deduplication and configured concurrency, alongside existing restart, HLS retry, and local-host rejection tests.

## Existing engine API and Android call path

- `HttpRangeDownloadEngine.probe` checks server range support and content length.
- `HttpRangeDownloadEngine.start(DownloadJob)` downloads ranges, checkpoints progress, resumes from valid checkpoints and atomically renames the completed partial file.
- `HlsStreamDownloadEngine.download` downloads a playlist and its segments; the current path is restart-on-retry, not pause/resume.
- Android `LocalBackend` routes `POST /api/download` to `DirectTransferManager.start` for direct HTTP/HLS jobs and delegates magnet jobs to the sandbox/aria2 path.
- Android `GET /api/downloads` combines torrent jobs, legacy HTTP jobs, direct jobs and completed library files for the Downloads screen.

## Known limitations

- The direct queue's concurrency limit applies to direct HTTP/HLS jobs. Torrent concurrency remains configured through the aria2 sandbox settings.
- HLS cannot pause at a segment checkpoint; retry restarts the playlist.
- A direct transfer that requires authorization headers is intentionally not persisted by the current manager.
- Automated test results must be taken from the GitHub Actions run; this document does not claim a passing run.

## Acceptance checks

- [x] Queue state is persisted and restored for direct jobs.
- [x] Direct jobs use bounded concurrency.
- [x] Transient HTTP failures retry with configurable exponential backoff.
- [x] Duplicate direct URL submissions are deduplicated.
- [x] Completed direct files are checked before being shown as complete.
- [x] HTTP range support and checkpoint resume are implemented in the engine.
- [x] HLS retry restarts safely rather than claiming resumability.
- [ ] GitHub Actions Android tests and download-engine tests pass.
- [ ] Owner verifies Android storage behavior and playback on device.

