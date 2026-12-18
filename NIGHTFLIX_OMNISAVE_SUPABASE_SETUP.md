# NightFlix OmniSave — Supabase setup

## Isolation and cost

- Supabase is the only planned cloud provider for OmniSave.
- Never point NightFlix at the existing unrelated Supabase project.
- The connected Supabase account currently has only the user's existing project. No new project was created, no project was modified, and no paid resource was provisioned.
- The SQL in `supabase/omnisave_schema.sql` is a deployment script only. It has not been executed.

## Client configuration

The Android Flutter app now declares the stable `supabase_flutter: ^2.18.5` dependency and contains `OmniSaveCloudSync`. Supabase initialization must be added only after a dedicated NightFlix project exists. Supply the NightFlix project URL and publishable key at runtime (for example through `--dart-define`); never commit service-role/secret keys.

Do not use the unrelated project's URL or publishable key.

## Authentication and sync contract

- Cloud sync requires a real Supabase Auth session.
- Each row is owned by `auth.uid()`; RLS denies access to other users' rows.
- The sync service merges local and remote rows by ID; the latest `updatedAt` wins.
- Deletions must be represented as tombstones using `deletedAt`, not physically removed locally, until all devices have synchronized.
- The UI must hide tombstones but retain them in local storage.
- Local storage remains the source of truth while offline; cloud sync must never block saving locally.

## Remaining Phase 1 integration work

1. Add the NightFlix-specific sign-in/sign-up UI and initialize Supabase only when dedicated runtime config is present.
2. Connect OmniSave create/edit/delete to the sync service and preserve tombstones.
3. Add conflict, offline/retry, and duplicate-across-device tests.
4. Provision a separate free NightFlix Supabase project only if the account permits it without charging; otherwise leave the backend ready and wait.
5. Run Flutter analysis and tests after dependency resolution, then verify with a dedicated project. No APK/release is part of this phase.

## Security

The publishable key is not a secret but must be paired with RLS. Never expose a service-role or secret key in Android, desktop frontend code, Git, or chat.
