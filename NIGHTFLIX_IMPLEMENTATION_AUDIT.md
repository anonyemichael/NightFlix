

### NightFlix Supabase project provisioned — 2026-12-18

- Created a separate Supabase project named `NightFlix` in the existing Free organization; quoted project cost was $0/month.
- Project ref: `omohksrscdnxhdloalbg`; region: `eu-west-1`; status verified `ACTIVE_HEALTHY`.
- Project URL: `https://omohksrscdnxhdloalbg.supabase.co`.
- The existing unrelated project was not modified.
- Applied migration `create_omnisave_links` to the new NightFlix project.
- Verified `public.omnisave_links` exists with RLS enabled, owner-scoped SELECT/INSERT/UPDATE/DELETE policies, authenticated-only grants, and the expected composite primary key and Auth user foreign key.
- Verified the migration is recorded and the table currently contains zero rows.
- The project's publishable key was retrieved for client configuration. No service-role/secret key was retrieved or exposed.
- Remaining: wire the project URL/publishable key into the app build configuration, then verify Auth, actual CRUD sync, RLS isolation, offline/retry behavior, and CI. Phase 1 is now provisioned but not yet end-to-end verified.
- No APK, release, merge, or change to `main`.
