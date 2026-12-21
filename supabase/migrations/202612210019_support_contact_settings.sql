-- Admin-managed WhatsApp customer support contact.
create table if not exists public.support_contact_settings (
  id integer primary key check (id = 1),
  whatsapp_number text,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);

insert into public.support_contact_settings (id, whatsapp_number)
values (1, null)
on conflict (id) do nothing;

alter table public.support_contact_settings enable row level security;

drop policy if exists "Authenticated members can read support contact" on public.support_contact_settings;
create policy "Authenticated members can read support contact"
on public.support_contact_settings
for select
to authenticated
using (true);

drop policy if exists "Admins can insert support contact" on public.support_contact_settings;
create policy "Admins can insert support contact"
on public.support_contact_settings
for insert
to authenticated
with check (
  exists (select 1 from public.admin_users au where au.user_id = auth.uid())
);

drop policy if exists "Admins can update support contact" on public.support_contact_settings;
create policy "Admins can update support contact"
on public.support_contact_settings
for update
to authenticated
using (
  exists (select 1 from public.admin_users au where au.user_id = auth.uid())
)
with check (
  exists (select 1 from public.admin_users au where au.user_id = auth.uid())
);

grant select on public.support_contact_settings to authenticated;
grant insert, update on public.support_contact_settings to authenticated;
