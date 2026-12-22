-- NovaHub: separate country task rewards from country-to-country referral commissions.
-- Withdrawal minimums remain in withdrawal_country_rules (migration 202612220001).
-- This migration creates editable admin data tables only. It does not change payout logic
-- or modify existing wallet balances/transactions.

-- 1) Task rewards: one editable amount per earning country, currency and task.
create table if not exists public.country_task_rewards (
  country text not null,
  currency text not null,
  task_key text not null check (task_key in (
    'chatting','teaching','surveys','tiktok','youtube',
    'hotel_reviews','app_reviews','writing_blogging','ai_training'
  )),
  reward_amount numeric(18,2) not null default 0 check (reward_amount >= 0),
  is_enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  primary key (country, task_key)
);

alter table public.country_task_rewards enable row level security;
drop policy if exists "Admins manage country task rewards" on public.country_task_rewards;
create policy "Admins manage country task rewards"
on public.country_task_rewards for all to authenticated
using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()))
with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

-- Carry forward existing task amounts so the new table starts with current settings.
insert into public.country_task_rewards
  (country,currency,task_key,reward_amount,is_enabled,updated_at,updated_by)
select country,currency,reward_key,reward_amount,is_enabled,now(),updated_by
from public.country_reward_matrix
where reward_key in (
  'chatting','teaching','surveys','tiktok','youtube',
  'hotel_reviews','app_reviews','writing_blogging','ai_training'
)
on conflict(country,task_key) do nothing;

create or replace function public.get_admin_country_task_rewards()
returns table (
  country text,
  currency text,
  task_key text,
  reward_amount numeric,
  is_enabled boolean,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if not public.is_novahub_admin() then
    raise exception 'Administrator access required';
  end if;

  return query
  select t.country,t.currency,t.task_key,t.reward_amount,t.is_enabled,t.updated_at
  from public.country_task_rewards t
  order by t.country,
    array_position(array[
      'chatting','teaching','surveys','tiktok','youtube',
      'hotel_reviews','app_reviews','writing_blogging','ai_training'
    ],t.task_key);
end;
$function$;

create or replace function public.admin_save_country_task_reward(
  p_country text,
  p_currency text,
  p_task_key text,
  p_reward_amount numeric,
  p_is_enabled boolean
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_country text := nullif(trim(p_country),'');
  v_currency text := upper(nullif(trim(p_currency),''));
begin
  if not public.is_novahub_admin() then
    raise exception 'Administrator access required';
  end if;
  if v_country is null or v_currency is null or v_currency !~ '^[A-Z]{3,5}$' then
    raise exception 'Country and currency are required';
  end if;
  if p_task_key not in (
    'chatting','teaching','surveys','tiktok','youtube',
    'hotel_reviews','app_reviews','writing_blogging','ai_training'
  ) then
    raise exception 'Invalid task reward type';
  end if;
  if p_reward_amount is null or p_reward_amount < 0 then
    raise exception 'Reward must be zero or greater';
  end if;

  insert into public.country_task_rewards
    (country,currency,task_key,reward_amount,is_enabled,updated_at,updated_by)
  values
    (v_country,v_currency,p_task_key,p_reward_amount,coalesce(p_is_enabled,false),now(),auth.uid())
  on conflict(country,task_key) do update
    set currency=excluded.currency,
        reward_amount=excluded.reward_amount,
        is_enabled=excluded.is_enabled,
        updated_at=now(),
        updated_by=auth.uid();
end;
$function$;

-- 2) Referral commissions: each sponsor-country table contains invitee-country rows.
-- All three amounts are in the sponsor's currency, and are independently editable.
create table if not exists public.country_referral_commissions (
  sponsor_country text not null,
  sponsor_currency text not null,
  invited_country text not null,
  level1_amount numeric(18,2) not null default 0 check (level1_amount >= 0),
  level2_amount numeric(18,2) not null default 0 check (level2_amount >= 0),
  level3_amount numeric(18,2) not null default 0 check (level3_amount >= 0),
  is_enabled boolean not null default false,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  primary key (sponsor_country, invited_country)
);

alter table public.country_referral_commissions enable row level security;
drop policy if exists "Admins manage country referral commissions" on public.country_referral_commissions;
create policy "Admins manage country referral commissions"
on public.country_referral_commissions for all to authenticated
using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()))
with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

-- Start with the Kenyan sponsor table only. Other invitee-country amounts are blank/disabled
-- until the administrator enters the intended figures. Kenya -> Kenya retains 80/3/2.
insert into public.country_referral_commissions
  (sponsor_country,sponsor_currency,invited_country,level1_amount,level2_amount,level3_amount,is_enabled)
values
  ('Kenya','KES','Kenya',80,3,2,true),
  ('Kenya','KES','Uganda',0,0,0,false),
  ('Kenya','KES','Cameroon',0,0,0,false),
  ('Kenya','KES','Tanzania',0,0,0,false),
  ('Kenya','KES','Ghana',0,0,0,false),
  ('Kenya','KES','Rwanda',0,0,0,false),
  ('Kenya','KES','Malawi',0,0,0,false)
on conflict(sponsor_country,invited_country) do nothing;

create or replace function public.get_admin_country_referral_commissions(
  p_sponsor_country text default 'Kenya'
)
returns table (
  sponsor_country text,
  sponsor_currency text,
  invited_country text,
  level1_amount numeric,
  level2_amount numeric,
  level3_amount numeric,
  is_enabled boolean,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if not public.is_novahub_admin() then
    raise exception 'Administrator access required';
  end if;

  return query
  select r.sponsor_country,r.sponsor_currency,r.invited_country,
         r.level1_amount,r.level2_amount,r.level3_amount,r.is_enabled,r.updated_at
  from public.country_referral_commissions r
  where lower(trim(r.sponsor_country))=lower(trim(coalesce(p_sponsor_country,'Kenya')))
  order by r.invited_country;
end;
$function$;

-- Add a new sponsor-country table (for example Uganda or Cameroon), prefilled with
-- the currently known invited countries. New invitee countries can be added by saving a row.
create or replace function public.admin_add_referral_sponsor_country(
  p_sponsor_country text,
  p_sponsor_currency text
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_country text := nullif(trim(p_sponsor_country),'');
  v_currency text := upper(nullif(trim(p_sponsor_currency),''));
begin
  if not public.is_novahub_admin() then
    raise exception 'Administrator access required';
  end if;
  if v_country is null or length(v_country)>80 then
    raise exception 'Enter a valid sponsor country';
  end if;
  if v_currency is null or v_currency !~ '^[A-Z]{3,5}$' then
    raise exception 'Enter a valid sponsor currency';
  end if;

  insert into public.country_referral_commissions
    (sponsor_country,sponsor_currency,invited_country,is_enabled)
  select v_country,v_currency,c.country,false
  from (values
    ('Kenya'),('Uganda'),('Cameroon'),('Tanzania'),('Ghana'),('Rwanda'),('Malawi')
  ) as c(country)
  on conflict(sponsor_country,invited_country) do update
    set sponsor_currency=excluded.sponsor_currency,
        updated_at=now(),
        updated_by=auth.uid();
end;
$function$;

create or replace function public.admin_save_country_referral_commission(
  p_sponsor_country text,
  p_sponsor_currency text,
  p_invited_country text,
  p_level1_amount numeric,
  p_level2_amount numeric,
  p_level3_amount numeric,
  p_is_enabled boolean
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_sponsor text := nullif(trim(p_sponsor_country),'');
  v_currency text := upper(nullif(trim(p_sponsor_currency),''));
  v_invited text := nullif(trim(p_invited_country),'');
begin
  if not public.is_novahub_admin() then
    raise exception 'Administrator access required';
  end if;
  if v_sponsor is null or v_invited is null or v_currency is null
     or v_currency !~ '^[A-Z]{3,5}$' then
    raise exception 'Sponsor country, invited country and currency are required';
  end if;
  if p_level1_amount is null or p_level1_amount<0
     or p_level2_amount is null or p_level2_amount<0
     or p_level3_amount is null or p_level3_amount<0 then
    raise exception 'Commission amounts must be zero or greater';
  end if;

  insert into public.country_referral_commissions (
    sponsor_country,sponsor_currency,invited_country,
    level1_amount,level2_amount,level3_amount,is_enabled,updated_at,updated_by
  )
  values (
    v_sponsor,v_currency,v_invited,
    p_level1_amount,p_level2_amount,p_level3_amount,
    coalesce(p_is_enabled,false),now(),auth.uid()
  )
  on conflict(sponsor_country,invited_country) do update
    set sponsor_currency=excluded.sponsor_currency,
        level1_amount=excluded.level1_amount,
        level2_amount=excluded.level2_amount,
        level3_amount=excluded.level3_amount,
        is_enabled=excluded.is_enabled,
        updated_at=now(),
        updated_by=auth.uid();
end;
$function$;

revoke all on function public.get_admin_country_task_rewards() from public,anon;
revoke all on function public.admin_save_country_task_reward(text,text,text,numeric,boolean) from public,anon;
revoke all on function public.get_admin_country_referral_commissions(text) from public,anon;
revoke all on function public.admin_add_referral_sponsor_country(text,text) from public,anon;
revoke all on function public.admin_save_country_referral_commission(text,text,text,numeric,numeric,numeric,boolean) from public,anon;

grant execute on function public.get_admin_country_task_rewards() to authenticated;
grant execute on function public.admin_save_country_task_reward(text,text,text,numeric,boolean) to authenticated;
grant execute on function public.get_admin_country_referral_commissions(text) to authenticated;
grant execute on function public.admin_add_referral_sponsor_country(text,text) to authenticated;
grant execute on function public.admin_save_country_referral_commission(text,text,text,numeric,numeric,numeric,boolean) to authenticated;
