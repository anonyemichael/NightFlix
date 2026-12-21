alter table public.cloud_seedbox_jobs
  drop constraint if exists cloud_seedbox_jobs_provider_check,
  drop constraint if exists cloud_seedbox_jobs_status_check,
  alter column source_ref drop not null;

alter table public.cloud_seedbox_jobs
  add constraint cloud_seedbox_jobs_provider_check check (provider = 'android_device'),
  add constraint cloud_seedbox_jobs_status_check
    check (status in ('queued','downloading','paused','completed','failed','cancelled'));

alter table public.cloud_seedbox_jobs
  add column if not exists source_host text,
  add column if not exists device_label text;

drop index if exists public.cloud_seedbox_jobs_user_active_fingerprint_idx;
create unique index cloud_seedbox_jobs_user_active_fingerprint_idx
  on public.cloud_seedbox_jobs (user_id, source_fingerprint)
  where status in ('queued','downloading','paused');

comment on table public.cloud_seedbox_jobs is
  'Per-user NightFlix Android device download ledger. Android performs transfers; Supabase stores sync metadata and status only.';
comment on column public.cloud_seedbox_jobs.source_ref is
  'Legacy nullable field; device download URLs are not persisted in Supabase.';
comment on column public.cloud_seedbox_jobs.source_fingerprint is
  'SHA-256 fingerprint used for per-user active-job deduplication without storing the source URL.';
