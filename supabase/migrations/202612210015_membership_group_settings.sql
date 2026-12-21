-- Nova Hub: administrator-managed membership / mentorship group invite link.
-- Run this as a NEW QUERY in the Supabase SQL Editor after the GitHub migration is committed.

create table if not exists public.membership_group_settings (
  id smallint primary key default 1 check (id = 1),
  group_url text not null,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null,
  constraint membership_group_settings_https_url
    check (group_url ~* '^https://[^[:space:]]+$')
);

alter table public.membership_group_settings enable row level security;

drop policy if exists "Authenticated members can view membership group link"
  on public.membership_group_settings;
create policy "Authenticated members can view membership group link"
  on public.membership_group_settings
  for select to authenticated
  using (true);

drop policy if exists "Admins can insert membership group link"
  on public.membership_group_settings;
create policy "Admins can insert membership group link"
  on public.membership_group_settings
  for insert to authenticated
  with check (
    exists (
      select 1 from public.admin_users
      where admin_users.user_id = (select auth.uid())
    )
  );

drop policy if exists "Admins can update membership group link"
  on public.membership_group_settings;
create policy "Admins can update membership group link"
  on public.membership_group_settings
  for update to authenticated
  using (
    exists (
      select 1 from public.admin_users
      where admin_users.user_id = (select auth.uid())
    )
  )
  with check (
    exists (
      select 1 from public.admin_users
      where admin_users.user_id = (select auth.uid())
    )
  );

grant select on public.membership_group_settings to authenticated;
grant insert, update on public.membership_group_settings to authenticated;
