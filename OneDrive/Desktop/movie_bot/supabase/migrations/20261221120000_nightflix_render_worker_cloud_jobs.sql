-- Move NightFlix cloud jobs from the retired Oracle Seedbox contract to the
-- dedicated Render worker. Keep the table name to preserve existing app code.
alter table public.cloud_seedbox_jobs
  drop constraint if exists cloud_seedbox_jobs_provider_check;

alter table public.cloud_seedbox_jobs
  alter column provider set default 'render_worker';

alter table public.cloud_seedbox_jobs
  add constraint cloud_seedbox_jobs_provider_check
  check (provider = 'render_worker');

alter table public.cloud_seedbox_jobs
  add column if not exists storage_path text,
  add column if not exists claimed_at timestamptz;

comment on table public.cloud_seedbox_jobs is
  'NightFlix per-user cloud media job ledger. Render worker claims jobs; Supabase owns job state and private media storage.';
comment on column public.cloud_seedbox_jobs.source_ref is
  'Private HTTPS source locator. Never return to the client or log this value.';
comment on column public.cloud_seedbox_jobs.storage_path is
  'Private object path in the nightflix-media Supabase Storage bucket.';

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'nightflix-media',
  'nightflix-media',
  false,
  524288000,
  array['video/mp4','video/webm','video/x-matroska','application/octet-stream']
)
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Users can read their own NightFlix cloud media" on storage.objects;
create policy "Users can read their own NightFlix cloud media"
  on storage.objects for select to authenticated
  using (
    bucket_id = 'nightflix-media'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

create or replace function public.claim_next_cloud_media_job()
returns setof public.cloud_seedbox_jobs
language plpgsql
security definer
set search_path = public
as $$
begin
  return query
  with next_job as (
    select id
    from public.cloud_seedbox_jobs
    where status = 'pending_dispatch'
    order by created_at asc
    for update skip locked
    limit 1
  )
  update public.cloud_seedbox_jobs as job
  set status = 'running',
      claimed_at = now(),
      updated_at = now()
  from next_job
  where job.id = next_job.id
  returning job.*;
end;
$$;

revoke all on function public.claim_next_cloud_media_job() from public, anon, authenticated;
grant execute on function public.claim_next_cloud_media_job() to service_role;
