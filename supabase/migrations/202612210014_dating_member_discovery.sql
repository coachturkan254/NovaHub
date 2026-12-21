-- Secure member discovery for NovaHub Dating.
-- Only authenticated, active adults with visible dating profiles can be returned.
create or replace function public.get_dating_discovery_profiles()
returns table (
  user_id uuid,
  username text,
  country text,
  photo_url text,
  bio text,
  interests text[],
  gender text,
  age integer
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_my_country text;
  v_my_gender text;
  v_my_interested text[];
  v_mode text;
  v_countries text[];
  v_my_age integer;
begin
  if v_user_id is null then
    raise exception 'Please sign in to discover members.';
  end if;

  select p.country, dp.gender, coalesce(dp.interested_in, '{}'),
         coalesce(dp.discovery_mode, 'my_country'),
         coalesce(dp.discovery_countries, '{}'),
         date_part('year', age(current_date, dp.date_of_birth))::integer
    into v_my_country, v_my_gender, v_my_interested, v_mode, v_countries, v_my_age
  from public.profiles p
  join public.dating_profiles dp on dp.user_id = p.id
  where p.id = v_user_id
    and p.account_status = 'active'
    and dp.is_visible = true
    and dp.date_of_birth <= current_date - interval '18 years';

  if not found or coalesce(v_my_age, 0) < 18 then
    raise exception 'Complete and make your visible 18+ dating profile before discovering members.';
  end if;

  return query
  select
    candidate.id,
    candidate.username::text,
    candidate.country::text,
    dating.photo_url::text,
    coalesce(dating.bio, '')::text,
    coalesce(dating.interests, '{}'::text[]),
    dating.gender::text,
    date_part('year', age(current_date, dating.date_of_birth))::integer
  from public.profiles candidate
  join public.dating_profiles dating on dating.user_id = candidate.id
  where candidate.id <> v_user_id
    and candidate.account_status = 'active'
    and dating.is_visible = true
    and dating.date_of_birth <= current_date - interval '18 years'
    and (
      v_mode = 'worldwide'
      or (v_mode = 'my_country' and candidate.country = v_my_country)
      or (v_mode = 'selected_countries' and candidate.country = any(v_countries))
    )
    and (
      coalesce(array_length(v_my_interested, 1), 0) = 0
      or 'everyone' = any(v_my_interested)
      or (dating.gender = 'woman' and 'women' = any(v_my_interested))
      or (dating.gender = 'man' and 'men' = any(v_my_interested))
      or (dating.gender = 'non-binary' and 'non-binary' = any(v_my_interested))
    )
    and (
      coalesce(array_length(dating.interested_in, 1), 0) = 0
      or 'everyone' = any(dating.interested_in)
      or (v_my_gender = 'woman' and 'women' = any(dating.interested_in))
      or (v_my_gender = 'man' and 'men' = any(dating.interested_in))
      or (v_my_gender = 'non-binary' and 'non-binary' = any(dating.interested_in))
    )
  order by dating.updated_at desc nulls last
  limit 100;
end;
$$;

revoke all on function public.get_dating_discovery_profiles() from public;
grant execute on function public.get_dating_discovery_profiles() to authenticated;
