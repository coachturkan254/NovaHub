-- NovaHub country reward matrix and converted withdrawal defaults.
-- Apply as a NEW QUERY in Supabase SQL Editor after this file is committed.
-- Referral rewards are configured in the sponsor's own country/currency.
-- Task rewards are configured in the earning member's own country/currency.

create table if not exists public.country_reward_matrix (
  country text not null,
  currency text not null,
  reward_key text not null check (reward_key in (
    'affiliate_l1','affiliate_l2','affiliate_l3','chatting','teaching',
    'surveys','tiktok','youtube','hotel_reviews','app_reviews',
    'writing_blogging','ai_training'
  )),
  reward_amount numeric(18,2) not null default 0 check (reward_amount >= 0),
  is_enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  primary key(country,reward_key)
);

alter table public.country_reward_matrix enable row level security;
drop policy if exists "Admins manage country reward matrix" on public.country_reward_matrix;
create policy "Admins manage country reward matrix"
on public.country_reward_matrix for all to authenticated
using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()))
with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

insert into public.country_reward_matrix(country,currency,reward_key,reward_amount,is_enabled)
values
('Kenya','KES','affiliate_l1',80,true),('Kenya','KES','affiliate_l2',3,true),('Kenya','KES','affiliate_l3',2,true),
('Kenya','KES','chatting',200,true),('Kenya','KES','teaching',200,true),('Kenya','KES','surveys',30,true),
('Kenya','KES','tiktok',50,true),('Kenya','KES','youtube',50,true),('Kenya','KES','hotel_reviews',150,true),
('Kenya','KES','app_reviews',50,true),('Kenya','KES','writing_blogging',100,true),('Kenya','KES','ai_training',50,true),
('Uganda','UGX','affiliate_l1',2646,true),('Uganda','UGX','affiliate_l2',99,true),('Uganda','UGX','affiliate_l3',66,true),
('Uganda','UGX','chatting',6626,true),('Uganda','UGX','teaching',6626,true),('Uganda','UGX','surveys',994,true),
('Uganda','UGX','tiktok',1657,true),('Uganda','UGX','youtube',1657,true),('Uganda','UGX','hotel_reviews',4969,true),
('Uganda','UGX','app_reviews',1657,true),('Uganda','UGX','writing_blogging',3313,true),('Uganda','UGX','ai_training',1657,true),
('Ghana','GHS','affiliate_l1',7.33,true),('Ghana','GHS','affiliate_l2',0.28,true),('Ghana','GHS','affiliate_l3',0.18,true),
('Ghana','GHS','chatting',18.33,true),('Ghana','GHS','teaching',18.33,true),('Ghana','GHS','surveys',2.75,true),
('Ghana','GHS','tiktok',4.58,true),('Ghana','GHS','youtube',4.58,true),('Ghana','GHS','hotel_reviews',13.75,true),
('Ghana','GHS','app_reviews',4.58,true),('Ghana','GHS','writing_blogging',9.17,true),('Ghana','GHS','ai_training',4.58,true),
('Cameroon','XAF','affiliate_l1',377,true),('Cameroon','XAF','affiliate_l2',14,true),('Cameroon','XAF','affiliate_l3',9,true),
('Cameroon','XAF','chatting',942,true),('Cameroon','XAF','teaching',942,true),('Cameroon','XAF','surveys',141,true),
('Cameroon','XAF','tiktok',236,true),('Cameroon','XAF','youtube',236,true),('Cameroon','XAF','hotel_reviews',706,true),
('Cameroon','XAF','app_reviews',236,true),('Cameroon','XAF','writing_blogging',471,true),('Cameroon','XAF','ai_training',236,true),
('Tanzania','TZS','affiliate_l1',1692,true),('Tanzania','TZS','affiliate_l2',63,true),('Tanzania','TZS','affiliate_l3',42,true),
('Tanzania','TZS','chatting',4229,true),('Tanzania','TZS','teaching',4229,true),('Tanzania','TZS','surveys',634,true),
('Tanzania','TZS','tiktok',1057,true),('Tanzania','TZS','youtube',1057,true),('Tanzania','TZS','hotel_reviews',3172,true),
('Tanzania','TZS','app_reviews',1057,true),('Tanzania','TZS','writing_blogging',2115,true),('Tanzania','TZS','ai_training',1057,true),
('Rwanda','RWF','affiliate_l1',907,true),('Rwanda','RWF','affiliate_l2',34,true),('Rwanda','RWF','affiliate_l3',23,true),
('Rwanda','RWF','chatting',2267,true),('Rwanda','RWF','teaching',2267,true),('Rwanda','RWF','surveys',340,true),
('Rwanda','RWF','tiktok',567,true),('Rwanda','RWF','youtube',567,true),('Rwanda','RWF','hotel_reviews',1701,true),
('Rwanda','RWF','app_reviews',567,true),('Rwanda','RWF','writing_blogging',1134,true),('Rwanda','RWF','ai_training',567,true),
('Malawi','MWK','affiliate_l1',1064,true),('Malawi','MWK','affiliate_l2',40,true),('Malawi','MWK','affiliate_l3',27,true),
('Malawi','MWK','chatting',2660,true),('Malawi','MWK','teaching',2660,true),('Malawi','MWK','surveys',399,true),
('Malawi','MWK','tiktok',665,true),('Malawi','MWK','youtube',665,true),('Malawi','MWK','hotel_reviews',1995,true),
('Malawi','MWK','app_reviews',665,true),('Malawi','MWK','writing_blogging',1330,true),('Malawi','MWK','ai_training',665,true)
on conflict(country,reward_key) do update
set currency=excluded.currency,
    reward_amount=excluded.reward_amount,
    is_enabled=true,
    updated_at=now();

create or replace function public.get_admin_country_reward_matrix()
returns table(country text,currency text,reward_key text,reward_amount numeric,is_enabled boolean,updated_at timestamptz)
language plpgsql security definer set search_path=''
as $$
begin
 if not public.is_novahub_admin() then raise exception 'Administrator access required'; end if;
 return query select r.country,r.currency,r.reward_key,r.reward_amount,r.is_enabled,r.updated_at
 from public.country_reward_matrix r
 order by r.country,array_position(array['affiliate_l1','affiliate_l2','affiliate_l3','chatting','teaching','surveys','tiktok','youtube','hotel_reviews','app_reviews','writing_blogging','ai_training'],r.reward_key);
end; $$;

create or replace function public.admin_save_country_reward(
 p_country text,p_currency text,p_reward_key text,p_reward_amount numeric,p_is_enabled boolean
) returns void language plpgsql security definer set search_path=''
as $$
declare v_country text:=nullif(trim(p_country),''); v_currency text:=upper(nullif(trim(p_currency),''));
begin
 if not public.is_novahub_admin() then raise exception 'Administrator access required'; end if;
 if v_country is null or v_currency is null or v_currency !~ '^[A-Z]{3,5}$' then raise exception 'Country and currency are required'; end if;
 if p_reward_key not in ('affiliate_l1','affiliate_l2','affiliate_l3','chatting','teaching','surveys','tiktok','youtube','hotel_reviews','app_reviews','writing_blogging','ai_training') then raise exception 'Invalid reward key'; end if;
 if p_reward_amount is null or p_reward_amount<0 then raise exception 'Reward must be zero or greater'; end if;
 insert into public.country_reward_matrix(country,currency,reward_key,reward_amount,is_enabled,updated_at,updated_by)
 values(v_country,v_currency,p_reward_key,p_reward_amount,coalesce(p_is_enabled,false),now(),auth.uid())
 on conflict(country,reward_key) do update set currency=excluded.currency,reward_amount=excluded.reward_amount,
 is_enabled=excluded.is_enabled,updated_at=now(),updated_by=auth.uid();
end; $$;

-- Populate the already-installed withdrawal matrix with the agreed country defaults.
insert into public.withdrawal_country_rules(country,currency,wallet_option,minimum_amount,is_enabled)
values
('Kenya','KES','affiliate',150,true),('Kenya','KES','chatting',1000,true),('Kenya','KES','teaching',1000,true),('Kenya','KES','surveys',1000,true),('Kenya','KES','tiktok',1000,true),('Kenya','KES','youtube',1000,true),('Kenya','KES','other_tasks',1000,true),
('Uganda','UGX','affiliate',4969,true),('Uganda','UGX','chatting',33127,true),('Uganda','UGX','teaching',33127,true),('Uganda','UGX','surveys',33127,true),('Uganda','UGX','tiktok',33127,true),('Uganda','UGX','youtube',33127,true),('Uganda','UGX','other_tasks',33127,true),
('Ghana','GHS','affiliate',13.75,true),('Ghana','GHS','chatting',91.67,true),('Ghana','GHS','teaching',91.67,true),('Ghana','GHS','surveys',91.67,true),('Ghana','GHS','tiktok',91.67,true),('Ghana','GHS','youtube',91.67,true),('Ghana','GHS','other_tasks',91.67,true),
('Cameroon','XAF','affiliate',706,true),('Cameroon','XAF','chatting',4708,true),('Cameroon','XAF','teaching',4708,true),('Cameroon','XAF','surveys',4708,true),('Cameroon','XAF','tiktok',4708,true),('Cameroon','XAF','youtube',4708,true),('Cameroon','XAF','other_tasks',4708,true),
('Tanzania','TZS','affiliate',3172,true),('Tanzania','TZS','chatting',21146,true),('Tanzania','TZS','teaching',21146,true),('Tanzania','TZS','surveys',21146,true),('Tanzania','TZS','tiktok',21146,true),('Tanzania','TZS','youtube',21146,true),('Tanzania','TZS','other_tasks',21146,true),
('Rwanda','RWF','affiliate',1701,true),('Rwanda','RWF','chatting',11337,true),('Rwanda','RWF','teaching',11337,true),('Rwanda','RWF','surveys',11337,true),('Rwanda','RWF','tiktok',11337,true),('Rwanda','RWF','youtube',11337,true),('Rwanda','RWF','other_tasks',11337,true),
('Malawi','MWK','affiliate',1995,true),('Malawi','MWK','chatting',13302,true),('Malawi','MWK','teaching',13302,true),('Malawi','MWK','surveys',13302,true),('Malawi','MWK','tiktok',13302,true),('Malawi','MWK','youtube',13302,true),('Malawi','MWK','other_tasks',13302,true)
on conflict(country,wallet_option) do update set currency=excluded.currency,minimum_amount=excluded.minimum_amount,is_enabled=excluded.is_enabled,updated_at=now();

revoke all on function public.get_admin_country_reward_matrix() from public,anon;
revoke all on function public.admin_save_country_reward(text,text,text,numeric,boolean) from public,anon;
grant execute on function public.get_admin_country_reward_matrix() to authenticated;
grant execute on function public.admin_save_country_reward(text,text,text,numeric,boolean) to authenticated;
