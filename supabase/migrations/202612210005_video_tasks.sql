-- NovaHub YouTube and TikTok watch-and-claim tasks.
-- Run as a NEW QUERY in Supabase SQL Editor after this file is committed.
-- All task availability uses the existing Africa/Nairobi timetable.

insert into public.task_weekly_schedule(task_key,task_label,days_of_week,is_active)
values
  ('youtube','YouTube Videos',array[0,1,2,3,4,5,6]::smallint[],true),
  ('tiktok','TikTok Videos',array[0,1,2,3,4,5,6]::smallint[],true)
on conflict (task_key) do nothing;

create table if not exists public.video_task_catalog (
  id uuid primary key default gen_random_uuid(),
  task_key text not null check (task_key in ('youtube','tiktok')),
  provider text not null check (provider in ('youtube','tiktok')),
  video_id text not null,
  video_url text not null,
  speaker_name text not null,
  video_title text not null,
  duration_seconds integer not null check (duration_seconds between 45 and 7200),
  display_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint video_task_catalog_provider_matches_task check (provider=task_key),
  constraint video_task_catalog_unique_video unique(task_key,provider,video_id)
);

create index if not exists video_task_catalog_active_order_idx
  on public.video_task_catalog(task_key,is_active,display_order);

-- Initial curated set: 8 YouTube clips and 8 TikTok posts.
-- YouTube embeds are limited to the first 60 seconds; TikTok clips are embedded from TikTok.
-- Speaker names are unique across both collections.
insert into public.video_task_catalog
  (task_key,provider,video_id,video_url,speaker_name,video_title,duration_seconds,display_order,is_active)
values
  ('youtube','youtube','IEkT-YatPnM','https://www.youtube.com/watch?v=IEkT-YatPnM','Jack Ma','Jack Ma: Lessons from building Alibaba',60,1,true),
  ('youtube','youtube','gNfCeDjE9xI','https://www.youtube.com/watch?v=gNfCeDjE9xI','Vusi Thembekwayo','Be patient, start small and think big',60,2,true),
  ('youtube','youtube','ogeT2UngxPg','https://www.youtube.com/watch?v=ogeT2UngxPg','Simon Sinek','The power of finding your WHY',60,3,true),
  ('youtube','youtube','QVGk_jwyBXI','https://www.youtube.com/watch?v=QVGk_jwyBXI','T.D. Jakes','Building a vision from the ground up',60,4,true),
  ('youtube','youtube','xFFs9UgOAlE','https://www.youtube.com/watch?v=xFFs9UgOAlE','Mark Zuckerberg','Ideas become clear as you work on them',60,5,true),
  ('youtube','youtube','foWMmY3xSuk','https://www.youtube.com/watch?v=foWMmY3xSuk','Peter Jones','How entrepreneurs build successful businesses',60,6,true),
  ('youtube','youtube','K2h_GIP019c','https://www.youtube.com/watch?v=K2h_GIP019c','Duncan Bannatyne','Wake up and change your life',60,7,true),
  ('youtube','youtube','UF8uR6Z6KLc','https://www.youtube.com/watch?v=UF8uR6Z6KLc','Steve Jobs','Stay hungry, stay foolish',60,8,true),
  ('tiktok','tiktok','7643500066883357965','https://www.tiktok.com/@garyvee/video/7643500066883357965','Gary Vaynerchuk','Whoever provides the most value wins',60,1,true),
  ('tiktok','tiktok','7695669365630323990','https://www.tiktok.com/@thereal_kiyosaki/video/7695669365630323990','Robert Kiyosaki','If you are young and broke, learn financial education',67,2,true),
  ('tiktok','tiktok','7210115149775064326','https://www.tiktok.com/@melrobbins/video/7210115149775064326','Mel Robbins','You can learn to become more present',60,3,true),
  ('tiktok','tiktok','7717073586292362526','https://www.tiktok.com/@patrickbetdavid/video/7717073586292362526','Patrick Bet-David','Never underestimate the power of great leadership',60,4,true),
  ('tiktok','tiktok','7711248734369221919','https://www.tiktok.com/@etthehiphoppreacher/video/7711248734369221919','Eric Thomas','There is a stronger version of you waiting to emerge',60,5,true),
  ('tiktok','tiktok','7657638794463677727','https://www.tiktok.com/@tonyrobbins/video/7657638794463677727','Tony Robbins','Take ownership of the meaning you give things',60,6,true),
  ('tiktok','tiktok','7716505736175553806','https://www.tiktok.com/@grantcardone/video/7716505736175553806','Grant Cardone','Success is strategy, not luck',60,7,true),
  ('tiktok','tiktok','7463227446360280350','https://www.tiktok.com/@lisa2motivate/video/7463227446360280350','Lisa Nichols','Falling is not failure: learn to fail forward',60,8,true)
on conflict (task_key,provider,video_id) do nothing;


alter table public.video_task_catalog enable row level security;
drop policy if exists "Members can read active video tasks" on public.video_task_catalog;
create policy "Members can read active video tasks"
  on public.video_task_catalog for select to authenticated
  using (is_active=true);
drop policy if exists "Admins manage video task catalogue" on public.video_task_catalog;
create policy "Admins manage video task catalogue"
  on public.video_task_catalog for all to authenticated
  using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()))
  with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

create table if not exists public.video_task_rewards (
  task_key text not null check (task_key in ('youtube','tiktok')),
  country text not null,
  currency text not null,
  reward_amount numeric(14,2) not null check (reward_amount>=0),
  is_active boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key(task_key,country,currency)
);

alter table public.video_task_rewards enable row level security;
drop policy if exists "Members can read active video reward rates" on public.video_task_rewards;
create policy "Members can read active video reward rates"
  on public.video_task_rewards for select to authenticated using (is_active=true);
drop policy if exists "Admins manage video reward rates" on public.video_task_rewards;
create policy "Admins manage video reward rates"
  on public.video_task_rewards for all to authenticated
  using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()))
  with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

insert into public.video_task_rewards(task_key,country,currency,reward_amount,is_active)
values
  ('youtube','Kenya','KES',100,true),
  ('tiktok','Kenya','KES',100,true)
on conflict (task_key,country,currency) do nothing;

create table if not exists public.video_watch_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  video_id uuid not null references public.video_task_catalog(id),
  task_key text not null check (task_key in ('youtube','tiktok')),
  schedule_date date not null,
  started_at timestamptz not null default now(),
  expires_at timestamptz not null default (now()+interval '2 hours'),
  claimed_at timestamptz,
  watched_seconds integer not null default 0 check (watched_seconds between 0 and 7200),
  last_heartbeat_at timestamptz,
  reward_amount numeric(14,2),
  currency text,
  created_at timestamptz not null default now(),
  constraint video_watch_session_unique_per_day unique(user_id,video_id,schedule_date)
);

create index if not exists video_watch_sessions_user_day_idx
  on public.video_watch_sessions(user_id,task_key,schedule_date);

alter table public.video_watch_sessions enable row level security;
drop policy if exists "Members can read their video watch sessions" on public.video_watch_sessions;
create policy "Members can read their video watch sessions"
  on public.video_watch_sessions for select to authenticated
  using (user_id=auth.uid());
drop policy if exists "Admins can read video watch sessions" on public.video_watch_sessions;
create policy "Admins can read video watch sessions"
  on public.video_watch_sessions for select to authenticated
  using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

create or replace function public.start_video_watch(p_video_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_user uuid:=auth.uid();
  v_video public.video_task_catalog%rowtype;
  v_session public.video_watch_sessions%rowtype;
  v_profile record;
  v_today date:=(now() at time zone 'Africa/Nairobi')::date;
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;

  select * into v_video from public.video_task_catalog
  where id=p_video_id and is_active=true;
  if not found then raise exception 'This video is no longer available.'; end if;

  if not exists(
    select 1 from public.task_weekly_schedule s
    where s.task_key=v_video.task_key and s.is_active
      and extract(dow from v_today)::integer=any(s.days_of_week)
  ) then
    raise exception '% Videos are not scheduled for today.',initcap(v_video.task_key);
  end if;

  select p.country,upper(p.currency) as currency,p.account_status
  into v_profile from public.profiles p where p.id=v_user;
  if not found then raise exception 'Member profile not found.'; end if;
  if v_profile.account_status<>'active' then raise exception 'Your account must be active before earning video rewards.'; end if;

  if exists(
    select 1 from public.task_schedule_completions c
    where c.user_id=v_user and c.task_key=v_video.task_key
      and c.item_key=p_video_id::text and c.schedule_date=v_today
  ) then
    raise exception 'You have already claimed this video today.';
  end if;

  select * into v_session from public.video_watch_sessions
  where user_id=v_user and video_id=p_video_id and schedule_date=v_today
  for update;

  if found then
    if v_session.claimed_at is not null then raise exception 'You have already claimed this video today.'; end if;
    if now()<v_session.expires_at then
      return jsonb_build_object('session_id',v_session.id,'started_at',v_session.started_at,
        'expires_at',v_session.expires_at,'minimum_watch_seconds',30,'watched_seconds',v_session.watched_seconds);
    end if;
    update public.video_watch_sessions set started_at=now(),expires_at=now()+interval '2 hours',watched_seconds=0,last_heartbeat_at=null
    where id=v_session.id returning * into v_session;
  else
    insert into public.video_watch_sessions(user_id,video_id,task_key,schedule_date)
    values(v_user,p_video_id,v_video.task_key,v_today)
    returning * into v_session;
  end if;

  return jsonb_build_object('session_id',v_session.id,'started_at',v_session.started_at,
    'expires_at',v_session.expires_at,'minimum_watch_seconds',30,'watched_seconds',v_session.watched_seconds);
end;
$$;

create or replace function public.record_video_watch_progress(p_session_id uuid)
returns integer
language plpgsql
security definer
set search_path=''
as $$
declare
  v_user uuid:=auth.uid();
  v_session public.video_watch_sessions%rowtype;
  v_today date:=(now() at time zone 'Africa/Nairobi')::date;
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;
  select * into v_session from public.video_watch_sessions
  where id=p_session_id and user_id=v_user for update;
  if not found then raise exception 'Watch session not found.'; end if;
  if v_session.claimed_at is not null then raise exception 'This video reward has already been claimed.'; end if;
  if now()>v_session.expires_at then raise exception 'This watch session expired. Please start the video again.'; end if;
  if v_session.schedule_date<>v_today then raise exception 'This video belongs to a previous timetable day.'; end if;
  if not exists(
    select 1 from public.task_weekly_schedule s
    where s.task_key=v_session.task_key and s.is_active
      and extract(dow from v_today)::integer=any(s.days_of_week)
  ) then raise exception 'This video task is not scheduled today.'; end if;

  if v_session.last_heartbeat_at is null
     or now()-v_session.last_heartbeat_at>=interval '900 milliseconds' then
    update public.video_watch_sessions
    set watched_seconds=least(7200,watched_seconds+1),last_heartbeat_at=now()
    where id=v_session.id returning watched_seconds into v_session.watched_seconds;
  end if;
  return v_session.watched_seconds;
end;
$$;

create or replace function public.claim_video_watch_reward(p_session_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_user uuid:=auth.uid();
  v_session public.video_watch_sessions%rowtype;
  v_profile record;
  v_reward numeric(14,2);
  v_currency text;
  v_today date:=(now() at time zone 'Africa/Nairobi')::date;
  v_inserted integer;
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;

  select * into v_session from public.video_watch_sessions
  where id=p_session_id and user_id=v_user for update;
  if not found then raise exception 'Watch session not found.'; end if;
  if v_session.claimed_at is not null then raise exception 'This video reward has already been claimed.'; end if;
  if now()>v_session.expires_at then raise exception 'This watch session expired. Please start the video again.'; end if;
  if v_session.schedule_date<>v_today then raise exception 'This video belongs to a previous timetable day.'; end if;
  if now()<v_session.started_at+interval '30 seconds' or v_session.watched_seconds<30 then
    raise exception 'Please keep the video playing for at least 30 seconds before claiming your reward.';
  end if;

  if not exists(
    select 1 from public.task_weekly_schedule s
    where s.task_key=v_session.task_key and s.is_active
      and extract(dow from v_today)::integer=any(s.days_of_week)
  ) then raise exception 'This video task is not scheduled today.'; end if;

  select p.country,upper(p.currency) as currency,p.account_status
  into v_profile from public.profiles p where p.id=v_user;
  if not found or v_profile.account_status<>'active' then
    raise exception 'Your account must remain active to receive this reward.';
  end if;

  select r.reward_amount,r.currency into v_reward,v_currency
  from public.video_task_rewards r
  where r.task_key=v_session.task_key and r.country=v_profile.country
    and upper(r.currency)=v_profile.currency and r.is_active=true;
  if v_reward is null then
    raise exception 'Video rewards are not configured for your country and currency yet.';
  end if;

  insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id)
  values(v_user,v_session.task_key,v_session.video_id::text,v_today,'video_watch_sessions',v_session.id)
  on conflict on constraint task_schedule_completion_unique do nothing;
  get diagnostics v_inserted=row_count;
  if v_inserted=0 then raise exception 'You have already completed this video in the current session.'; end if;

  if v_reward>0 then
    insert into public.wallet_transactions(user_id,wallet_type,transaction_type,amount,currency,description,idempotency_key)
    values(v_user,v_session.task_key,'task_reward',v_reward,v_currency,
      initcap(v_session.task_key)||' video reward','video_reward:'||v_session.id::text)
    on conflict(idempotency_key) do nothing;
    if not found then raise exception 'This video reward has already been credited.'; end if;

    insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
    values(v_user,v_session.task_key,v_reward,v_currency)
    on conflict on constraint wallet_accounts_user_id_wallet_type_key
    do update set balance=public.wallet_accounts.balance+excluded.balance,
      currency=excluded.currency,updated_at=now();
  end if;

  update public.video_watch_sessions
  set claimed_at=now(),reward_amount=v_reward,currency=v_currency
  where id=v_session.id;

  return jsonb_build_object('status','claimed','reward_amount',v_reward,'currency',v_currency,
    'wallet_type',v_session.task_key,'video_id',v_session.video_id);
end;
$$;

revoke all on function public.start_video_watch(uuid) from public,anon;
revoke all on function public.record_video_watch_progress(uuid) from public,anon;
revoke all on function public.claim_video_watch_reward(uuid) from public,anon;
grant execute on function public.start_video_watch(uuid) to authenticated;
grant execute on function public.record_video_watch_progress(uuid) to authenticated;
grant execute on function public.claim_video_watch_reward(uuid) to authenticated;

-- NOTE: add only creator-published or otherwise licensed video links to video_task_catalog.
-- This migration intentionally does not copy or re-host copyrighted videos.
