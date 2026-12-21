-- Nova Hub member profile photos and sponsor display.
-- Run this as a NEW QUERY in Supabase SQL Editor.

alter table public.profiles
  add column if not exists avatar_url text;

-- Members may update their own profile row (including their avatar URL).
drop policy if exists "Members can update their own profile" on public.profiles;
create policy "Members can update their own profile"
  on public.profiles
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

-- Private ownership folders with public read access for profile images.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'profile-photos',
  'profile-photos',
  true,
  4194304,
  array['image/jpeg','image/png','image/webp','image/gif']
)
on conflict (id) do update
set public = true,
    file_size_limit = 4194304,
    allowed_mime_types = array['image/jpeg','image/png','image/webp','image/gif'];

drop policy if exists "Members can upload their own profile photos" on storage.objects;
create policy "Members can upload their own profile photos"
  on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'profile-photos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "Members can update their own profile photos" on storage.objects;
create policy "Members can update their own profile photos"
  on storage.objects
  for update to authenticated
  using (
    bucket_id = 'profile-photos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  )
  with check (
    bucket_id = 'profile-photos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "Members can delete their own profile photos" on storage.objects;
create policy "Members can delete their own profile photos"
  on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'profile-photos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

grant update (avatar_url) on public.profiles to authenticated;
