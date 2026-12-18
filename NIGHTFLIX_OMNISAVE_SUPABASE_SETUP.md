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

- Applied migration: `create_omnisave_links`
- Table: `public.omnisave_links`
- Primary key: `(user_id, id)`
- Foreign key: `user_id -> auth.users(id)`
- RLS is enabled.
- Four policies restrict SELECT, INSERT, UPDATE, and DELETE to the authenticated owner (`auth.uid() = user_id`).
- `anon` has no table privileges; authenticated users have only the required CRUD privileges.
- Verified after deployment: table exists, RLS enabled, all four policies present, migration recorded.
- No user data was inserted.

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

1. Verify email/password sign-up and sign-in with a test account.
2. Verify save/edit/delete sync and RLS isolation using two separate test accounts.
3. Run Flutter analysis and tests after dependency resolution.
4. Verify offline/retry and cross-device conflict behavior.
5. No APK/release is part of this phase.

## Security

The publishable key is not a secret but must be paired with RLS. Never expose a service-role or secret key in Android, desktop frontend code, Git, or chat.
