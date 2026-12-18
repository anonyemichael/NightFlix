# Phase 4 — Playback reliability and session experience

## Objective

Make the existing NightFlix native player dependable for media sources that are supplied through documented, authorized endpoints. This phase improves the playback path; it does not discover or extract third-party streams.

## Existing player capabilities found in the repository

- Native playback through media_kit.
- Buffering and startup timeout feedback.
- Codec-failure retry using software decoding.
- Resume position persistence and continue-watching prompt.
- Audio, subtitle, and video track selection.
- Playback speed, seek controls, fit/fill, and sleep timer.

## Phase 4 work checklist

1. Add automated tests for the validated source-to-player handoff and invalid-source rejection.
2. Review lifecycle cleanup, player disposal, and progress persistence for race conditions.
3. Verify startup timeout, retry, and codec fallback behavior through tests where the platform permits.
4. Verify source errors are surfaced without exposing sensitive URL query tokens or authorization headers.
5. Run Flutter analyze and the Android test suite in CI.
6. Only after automated checks pass, perform device playback verification.

## Provider boundary

HiAnime and NetNaija remain catalogue-only until their official playback API contracts, approved media hostnames, and playback terms are supplied. No scraping of player internals, hidden manifests, private endpoints, DRM circumvention, or adult-content sources is part of this phase.

## Completion criteria

Phase 4 is complete only when automated checks pass and the playback lifecycle/error handling review is documented. Device verification remains the final step.
