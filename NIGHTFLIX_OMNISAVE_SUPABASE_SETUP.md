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

The Android Flutter app declares `supabase_flutter: ^2.18.5` and contains `OmniSaveCloudSync`. Supply these compile-time values:

- `NIGHTFLIX_SUPABASE_URL=https://omohksrscdnxhdloalbg.supabase.co`
- `NIGHTFLIX_SUPABASE_PUBLISHABLE_KEY`: use the project's publishable key from Supabase API Keys.

Example local build flags:

```bash
flutter run --dart-define=NIGHTFLIX_SUPABASE_URL=https://omohksrscdnxhdloalbg.supabase.co --dart-define=NIGHTFLIX_SUPABASE_PUBLISHABLE_KEY=<publishable-key>
```

Never use a service-role/secret key in Android, desktop frontend code, Git, or chat. The publishable key is intended for clients, but must always be paired with RLS.

## Authentication and sync contract

- Cloud sync requires a real Supabase Auth session.
- Each row is owned by `auth.uid()`; RLS denies access to other users' rows.
- The sync service merges local and remote rows by ID; the latest `updatedAt` wins.
- Deletions are represented as tombstones using `deletedAt`, not physically removed locally, until all devices have synchronized.
- The UI hides tombstones but retains them in local storage.
- Local storage remains usable while offline; cloud sync must never block saving locally.

## Remaining Phase 1 verification

1. Add the project URL and publishable key to the Android build/runtime configuration.
2. Verify email/password sign-up and sign-in with a test account.
3. Verify save/edit/delete sync and RLS isolation using two separate test accounts.
4. Run Flutter analysis and tests after dependency resolution.
5. Verify offline/retry and cross-device conflict behavior.
6. No APK/release is part of this phase.

## Security

The publishable key is not a secret but must be paired with RLS. Never expose a service-role or secret key in Android, desktop frontend code, Git, or chat.
