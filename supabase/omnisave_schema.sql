-- NightFlix OmniSave schema.
-- This is a deployment script, not an applied migration. It is intentionally
-- NOT deployed to the user's existing Supabase project.
-- Apply only to a separately provisioned NightFlix project after credentials
-- and free-tier availability have been confirmed.

create table if not exists public.omnisave_links (
  user_id uuid not null references auth.users(id) on delete cascade,
  id text not null,
  provider_id text not null default 'external',
  provider_name text not null default 'External link',
  provider_homepage text not null default '',
  host text not null,
  url text not null,
  normalized_url text not null,
  title text not null default '',
  notes text not null default '',
  status text not null default 'saved',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  primary key (user_id, id),
  constraint omnisave_url_length check (char_length(url) between 1 and 4096),
  constraint omnisave_title_length check (char_length(title) <= 180),
  constraint omnisave_notes_length check (char_length(notes) <= 2000),
  constraint omnisave_status_check check (status in ('saved', 'archived'))
);

create index if not exists omnisave_links_user_updated_idx
  on public.omnisave_links (user_id, updated_at desc);

alter table public.omnisave_links enable row level security;

drop policy if exists "Users read their own OmniSave links" on public.omnisave_links;
create policy "Users read their own OmniSave links"
  on public.omnisave_links for select to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists "Users create their own OmniSave links" on public.omnisave_links;
create policy "Users create their own OmniSave links"
  on public.omnisave_links for insert to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users update their own OmniSave links" on public.omnisave_links;
create policy "Users update their own OmniSave links"
  on public.omnisave_links for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users delete their own OmniSave links" on public.omnisave_links;
create policy "Users delete their own OmniSave links"
  on public.omnisave_links for delete to authenticated
  using ((select auth.uid()) = user_id);

grant select, insert, update, delete on public.omnisave_links to authenticated;
revoke all on public.omnisave_links from anon;
