# NightFlix OmniSave — Supabase setup

## Dedicated project

- Project: `NightFlix`
- Project ref: `omohksrscdnxhdloalbg`
- Organization: `anonyemichael's Org` (Free plan)
- Region: `eu-west-1` (Ireland)
- Project URL: `https://omohksrscdnxhdloalbg.supabase.co`
- Provisioned on 2026-12-18 at a quoted project cost of $0/month.
- This is a separate project. Do not use or modify the existing KCM/VitaNet project.

## Database deployment

- Applied migrations: `create_omnisave_links`, `tighten_omnisave_table_privileges`.
- Table: `public.omnisave_links`
- Primary key: `(user_id, id)`
- Foreign key: `user_id -> auth.users(id)`
- RLS is enabled.
- Four policies restrict SELECT, INSERT, UPDATE, and DELETE to the authenticated owner (`auth.uid() = user_id`).
- `anon` has no table privileges; authenticated users have only the required CRUD privileges.
- Security advisor scan returned no findings at the time of the check.

## Test accounts and database-level RLS verification

- Two Supabase Auth test users were created in the NightFlix project and both were confirmed.
- Verified the owner can insert and read their own row.
- Verified a second authenticated user cannot read, update, or delete the first user's row.
- Verified a user cannot forge another user's `user_id` during INSERT; Postgres rejected the insert with an RLS policy violation.
- Verified the owner can update and delete their own row.
- All probe rows were run inside rolled-back transactions; a follow-up query confirmed no temporary RLS test rows remain.
- These are database-level policy tests using authenticated role/JWT claim simulation. They do not prove email/password login or the Flutter app's live HTTP sync flow.

## Client configuration

The Android Flutter app declares `supabase_flutter: ^2.18.5` and contains `OmniSaveCloudSync`. The dedicated project URL and publishable key are configured as safe client defaults in `lib/backend/omnisave_cloud_config.dart`. They can be overridden with `NIGHTFLIX_SUPABASE_URL` and `NIGHTFLIX_SUPABASE_PUBLISHABLE_KEY` dart-defines when needed.

The publishable key is designed for client applications. Never use a service-role/secret key in Android, desktop frontend code, Git, or chat. RLS must remain enabled.

## Authentication and sync contract

- Cloud sync requires a real Supabase Auth session.
- Each row is owned by `auth.uid()`; RLS denies access to other users' rows.
- The sync service merges local and remote rows by ID; the latest `updatedAt` wins.
- Deletions are represented as tombstones using `deletedAt`, not physically removed locally, until all devices have synchronized.
- The UI hides tombstones but retains them in local storage.
- Local storage remains usable while offline; cloud sync must never block saving locally.

## Remaining Phase 1 verification

1. Exercise email/password sign-in from the Flutter app with one of the confirmed test accounts.
2. Verify actual app save/edit/delete sync and two-account isolation over the Supabase HTTP API.
3. Verify offline/retry and cross-device conflict behavior.
4. No APK/release is part of this phase.

## CI verification

GitHub Actions run `50287092411` passed all four jobs:
- Android static analysis, Flutter unit tests, and native Kotlin compilation (no APK).
- Desktop frontend build.
- Python backend tests.
- Download-engine tests.

## Security

The publishable key is not a secret but must be paired with RLS. Never expose a service-role or secret key in Android, desktop frontend code, Git, or chat.
