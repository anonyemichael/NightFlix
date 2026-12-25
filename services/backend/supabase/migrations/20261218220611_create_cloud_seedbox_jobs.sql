create table if not exists public.cloud_seedbox_jobs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  client_request_id uuid not null,
  source_fingerprint text not null check (source_fingerprint ~ '^[a-f0-9]{64}$'),
  source_ref text not null check (char_length(source_ref) between 1 and 4096),
  display_title text not null default '' check (char_length(display_title) <= 180),
  provider text not null default 'oracle_seedbox' check (provider = 'oracle_seedbox'),
  status text not null default 'pending_dispatch'
    check (status in ('pending_dispatch','queued','preparing','running','completed','failed','cancel_requested','cancelled')),
  progress numeric(5,2) not null default 0 check (progress >= 0 and progress <= 100),
  completed_bytes bigint not null default 0 check (completed_bytes >= 0),
  total_bytes bigint not null default 0 check (total_bytes >= 0),
  remote_job_id text,
  error_code text,
  error_message text check (error_message is null or char_length(error_message) <= 500),
  remote_metadata jsonb not null default '{}'::jsonb,
  last_polled_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, client_request_id)
);

create index if not exists cloud_seedbox_jobs_user_created_idx
  on public.cloud_seedbox_jobs (user_id, created_at desc);
create index if not exists cloud_seedbox_jobs_user_status_idx
  on public.cloud_seedbox_jobs (user_id, status);

create unique index if not exists cloud_seedbox_jobs_user_active_fingerprint_idx
  on public.cloud_seedbox_jobs (user_id, source_fingerprint)
  where status in ('pending_dispatch','queued','preparing','running','cancel_requested');

alter table public.cloud_seedbox_jobs enable row level security;

drop policy if exists "Users can view their own cloud seedbox jobs" on public.cloud_seedbox_jobs;
create policy "Users can view their own cloud seedbox jobs"
  on public.cloud_seedbox_jobs for select to authenticated
  using ((select auth.uid()) = user_id);

revoke all on public.cloud_seedbox_jobs from anon, authenticated;
grant select on public.cloud_seedbox_jobs to authenticated;

comment on table public.cloud_seedbox_jobs is
  'Per-user Cloud Seedbox job ledger. Mutations are performed only by authenticated Edge Functions; remote credentials stay server-side.';
comment on column public.cloud_seedbox_jobs.source_ref is
  'Private source locator needed by the server-side Seedbox adapter; never return this value to other users.';
comment on column public.cloud_seedbox_jobs.source_fingerprint is
  'SHA-256 fingerprint used for per-user active-job deduplication.';
