-- NovaHub timetable-driven task availability and per-item completion.
-- Run as a NEW QUERY in Supabase SQL Editor after this migration is committed.
-- All timetable days and completion periods use Africa/Nairobi (EAT).

create table if not exists public.task_weekly_schedule (
  task_key text primary key,
  task_label text not null,
  days_of_week smallint[] not null,
  is_active boolean not null default true,
  updated_at timestamptz not null default now(),
  constraint task_weekly_schedule_days_valid
    check (days_of_week <@ array[0,1,2,3,4,5,6]::smallint[])
);

alter table public.task_weekly_schedule enable row level security;

drop policy if exists "Members can read task timetable" on public.task_weekly_schedule;
create policy "Members can read task timetable"
  on public.task_weekly_schedule for select to authenticated using (true);

drop policy if exists "Admins manage task timetable" on public.task_weekly_schedule;
create policy "Admins manage task timetable"
  on public.task_weekly_schedule for all to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

-- Day numbers: Sunday=0, Monday=1, ... Saturday=6.
-- These initial days are mapped from the current Weekly Timetable on the dashboard.
-- Admins can change the days later without changing application code.
insert into public.task_weekly_schedule(task_key,task_label,days_of_week,is_active) values
  ('surveys','Surveys',array[1,5]::smallint[],true),
  ('chatting','Chatting',array[2,5]::smallint[],true),
  ('teaching','Teaching',array[0,6]::smallint[],true),
  ('app_reviews','App Reviews',array[0,4]::smallint[],true),
  ('hotel_reviews','Hotel Reviews',array[0,5]::smallint[],true)
on conflict (task_key) do nothing;

create table if not exists public.task_schedule_completions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  task_key text not null,
  item_key text not null,
  schedule_date date not null,
  source_table text not null,
  source_id uuid,
  completed_at timestamptz not null default now(),
  constraint task_schedule_completion_unique
    unique (user_id,task_key,item_key,schedule_date)
);

create index if not exists task_schedule_completions_user_day_idx
  on public.task_schedule_completions(user_id,task_key,schedule_date);

alter table public.task_schedule_completions enable row level security;

drop policy if exists "Members read their task completions" on public.task_schedule_completions;
create policy "Members read their task completions"
  on public.task_schedule_completions for select to authenticated
  using (user_id = auth.uid());

drop policy if exists "Admins read task completions" on public.task_schedule_completions;
create policy "Admins read task completions"
  on public.task_schedule_completions for select to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

create or replace function public.get_task_schedule_status(p_task_key text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_days smallint[];
  v_active boolean;
  v_label text;
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_today_dow integer;
  v_scheduled_today boolean := false;
  v_next_date date;
  v_next_at timestamptz;
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;

  select s.days_of_week,s.is_active,s.task_label
    into v_days,v_active,v_label
  from public.task_weekly_schedule s
  where s.task_key = lower(trim(p_task_key));

  if not found then
    raise exception 'No timetable has been configured for this task yet.';
  end if;

  v_today_dow := extract(dow from v_today)::integer;
  v_scheduled_today := coalesce(v_active,false) and v_today_dow = any(coalesce(v_days,array[]::smallint[]));

  select (v_today + n)::date
    into v_next_date
  from generate_series(1,7) as n
  where extract(dow from (v_today + n))::integer = any(coalesce(v_days,array[]::smallint[]))
  order by n
  limit 1;

  if v_next_date is not null then
    v_next_at := v_next_date::timestamp at time zone 'Africa/Nairobi';
  end if;

  return jsonb_build_object(
    'task_key',lower(trim(p_task_key)),
    'task_label',v_label,
    'is_active',coalesce(v_active,false),
    'is_scheduled_today',v_scheduled_today,
    'schedule_date',case when v_scheduled_today then v_today else null end,
    'days_of_week',coalesce(v_days,array[]::smallint[]),
    'next_available_at',v_next_at,
    'seconds_remaining',case when v_next_at is null then null else greatest(0,ceil(extract(epoch from (v_next_at-now())))::bigint) end,
    'timezone','Africa/Nairobi'
  );
end;
$$;

revoke all on function public.get_task_schedule_status(text) from public,anon;
grant execute on function public.get_task_schedule_status(text) to authenticated;

-- App Reviews: one submission per app per scheduled session date, preserving all older reviews.
alter table public.app_review_submissions
  add column if not exists schedule_date date;

update public.app_review_submissions
set schedule_date = (created_at at time zone 'Africa/Nairobi')::date
where schedule_date is null;

alter table public.app_review_submissions
  alter column schedule_date set default ((now() at time zone 'Africa/Nairobi')::date),
  alter column schedule_date set not null;

alter table public.app_review_submissions
  drop constraint if exists app_review_submissions_user_id_app_id_key;

create unique index if not exists app_review_submissions_user_app_schedule_uidx
  on public.app_review_submissions(user_id,app_id,schedule_date);

-- Hotel Reviews: one submission per hotel per scheduled session date, preserving all older reviews.
alter table public.hotel_review_submissions
  add column if not exists schedule_date date;

update public.hotel_review_submissions
set schedule_date = (created_at at time zone 'Africa/Nairobi')::date
where schedule_date is null;

alter table public.hotel_review_submissions
  alter column schedule_date set default ((now() at time zone 'Africa/Nairobi')::date),
  alter column schedule_date set not null;

alter table public.hotel_review_submissions
  drop constraint if exists hotel_review_submissions_user_id_hotel_id_key;

create unique index if not exists hotel_review_submissions_user_hotel_schedule_uidx
  on public.hotel_review_submissions(user_id,hotel_id,schedule_date);

-- Record each claimed app review in the central per-user completion ledger.
create or replace function public.claim_app_review_reward(p_submission_id uuid)
returns table(reward_amount numeric,currency text,wallet_type text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_submission public.app_review_submissions%rowtype;
  v_amount numeric(12,2);
  v_currency text;
  v_words integer;
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_inserted integer;
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;

  select * into v_submission
  from public.app_review_submissions
  where id=p_submission_id and user_id=auth.uid()
  for update;

  if not found then raise exception 'App review submission not found.'; end if;
  if v_submission.claimed_at is not null then raise exception 'Reward already claimed for this app.'; end if;
  if v_submission.schedule_date <> v_today then raise exception 'This app review belongs to a previous timetable session. You can review this app again on its next scheduled day.'; end if;

  if not exists (
    select 1 from public.task_weekly_schedule s
    where s.task_key='app_reviews' and s.is_active
      and extract(dow from v_today)::integer = any(s.days_of_week)
  ) then raise exception 'App Reviews are not scheduled for today. Please return on the next scheduled day.'; end if;

  v_words := cardinality(regexp_split_to_array(trim(v_submission.review_text), E'\\s+'));
  if v_words < 30 then raise exception 'Please write at least 30 words before claiming your reward.'; end if;

  if not exists (select 1 from public.profiles p where p.id=auth.uid() and p.account_status='active') then
    raise exception 'Your account must be active to claim a reward.';
  end if;

  insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id)
  values (auth.uid(),'app_reviews',v_submission.app_id::text,v_today,'app_review_submissions',v_submission.id)
  on conflict on constraint task_schedule_completion_unique do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted=0 then raise exception 'You have already completed this app review in the current timetable session.'; end if;

  select r.reward_amount,upper(r.currency) into v_amount,v_currency
  from public.app_review_rewards r
  where upper(r.country)='GLOBAL' and upper(r.currency)='KES' and r.is_active=true;

  if v_amount is null or v_amount<=0 then raise exception 'The worldwide App Reviews reward has not been configured.'; end if;

  insert into public.wallet_transactions(user_id,wallet_type,transaction_type,amount,currency,description,idempotency_key)
  values (auth.uid(),'app_reviews','task_reward',v_amount,v_currency,'App review writing reward','app_review_reward:'||v_submission.id::text)
  on conflict (idempotency_key) do nothing;
  if not found then raise exception 'Reward already claimed for this app.'; end if;

  insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
  values (auth.uid(),'app_reviews',v_amount,v_currency)
  on conflict on constraint wallet_accounts_user_id_wallet_type_key
  do update set balance=public.wallet_accounts.balance+excluded.balance,currency=excluded.currency,updated_at=now();

  update public.app_review_submissions set claimed_at=now() where id=v_submission.id;
  return query select v_amount,v_currency,'app_reviews'::text;
end;
$$;

revoke all on function public.claim_app_review_reward(uuid) from public,anon;
grant execute on function public.claim_app_review_reward(uuid) to authenticated;

-- Record each claimed hotel review in the central per-user completion ledger.
create or replace function public.claim_hotel_review_reward(p_submission_id uuid)
returns table(reward_amount numeric,currency text,wallet_type text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_submission public.hotel_review_submissions%rowtype;
  v_amount numeric(12,2);
  v_currency text;
  v_words integer;
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_inserted integer;
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;

  select * into v_submission
  from public.hotel_review_submissions
  where id=p_submission_id and user_id=auth.uid()
  for update;

  if not found then raise exception 'Hotel review submission not found.'; end if;
  if v_submission.claimed_at is not null then raise exception 'Reward already claimed for this hotel review.'; end if;
  if v_submission.schedule_date <> v_today then raise exception 'This hotel review belongs to a previous timetable session. You can review this hotel again on its next scheduled day.'; end if;

  if not exists (
    select 1 from public.task_weekly_schedule s
    where s.task_key='hotel_reviews' and s.is_active
      and extract(dow from v_today)::integer = any(s.days_of_week)
  ) then raise exception 'Hotel Reviews are not scheduled for today. Please return on the next scheduled day.'; end if;

  v_words := cardinality(regexp_split_to_array(trim(v_submission.review_text), E'\\s+'));
  if v_words < 50 then raise exception 'Please write at least 50 words before claiming your reward.'; end if;

  if not exists (select 1 from public.profiles p where p.id=auth.uid() and p.account_status='active') then
    raise exception 'Your account must be active to claim a reward.';
  end if;

  insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id)
  values (auth.uid(),'hotel_reviews',v_submission.hotel_id::text,v_today,'hotel_review_submissions',v_submission.id)
  on conflict on constraint task_schedule_completion_unique do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted=0 then raise exception 'You have already completed this hotel review in the current timetable session.'; end if;

  select r.reward_amount,upper(r.currency) into v_amount,v_currency
  from public.hotel_review_rewards r
  where upper(r.country)='GLOBAL' and upper(r.currency)='KES' and r.is_active=true;

  if v_amount is null or v_amount<=0 then raise exception 'The worldwide Hotel Reviews reward has not been configured.'; end if;

  insert into public.wallet_transactions(user_id,wallet_type,transaction_type,amount,currency,description,idempotency_key)
  values (auth.uid(),'hotel_reviews','task_reward',v_amount,v_currency,'Hotel review writing reward','hotel_review_reward:'||v_submission.id::text)
  on conflict (idempotency_key) do nothing;
  if not found then raise exception 'Reward already claimed for this hotel review.'; end if;

  insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
  values (auth.uid(),'hotel_reviews',v_amount,v_currency)
  on conflict on constraint wallet_accounts_user_id_wallet_type_key
  do update set balance=public.wallet_accounts.balance+excluded.balance,currency=excluded.currency,updated_at=now();

  update public.hotel_review_submissions set claimed_at=now() where id=v_submission.id;
  return query select v_amount,v_currency,'hotel_reviews'::text;
end;
$$;

revoke all on function public.claim_hotel_review_reward(uuid) from public,anon;
grant execute on function public.claim_hotel_review_reward(uuid) to authenticated;

-- Chatting and Teaching partner completion is keyed by the individual partner and scheduled date.
alter table public.practice_sessions add column if not exists person_key text;
alter table public.practice_sessions add column if not exists schedule_date date;

update public.practice_sessions
set person_key=lower(trim(profile_name)),
    schedule_date=(created_at at time zone 'Africa/Nairobi')::date
where person_key is null or schedule_date is null;

alter table public.practice_sessions
  alter column person_key set not null,
  alter column schedule_date set default ((now() at time zone 'Africa/Nairobi')::date),
  alter column schedule_date set not null;

create index if not exists practice_sessions_user_activity_day_idx
  on public.practice_sessions(user_id,activity_type,schedule_date,person_key,claimed_at);

drop function if exists public.start_practice_session(text,text,text);

create or replace function public.start_practice_session(
  p_activity_type text,
  p_profile_name text,
  p_language text,
  p_person_key text
)
returns table(session_id uuid,started_at timestamptz,expires_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_status text;
  v_id uuid;
  v_started timestamptz := now();
  v_task_key text;
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
begin
  if v_user_id is null then raise exception 'Please sign in again.'; end if;
  if p_activity_type not in ('chatting','teaching') then raise exception 'Invalid practice type.'; end if;
  if length(trim(coalesce(p_profile_name,'')))=0 or length(p_profile_name)>100 then raise exception 'Invalid practice profile.'; end if;
  if length(trim(coalesce(p_person_key,'')))=0 or length(p_person_key)>160 then raise exception 'Invalid practice partner key.'; end if;

  v_task_key := p_activity_type;
  if not exists (
    select 1 from public.task_weekly_schedule s
    where s.task_key=v_task_key and s.is_active
      and extract(dow from v_today)::integer = any(s.days_of_week)
  ) then
    raise exception '% is not scheduled for today. Please return on the next scheduled day.',initcap(v_task_key);
  end if;

  select p.account_status into v_status from public.profiles p where p.id=v_user_id;
  if v_status is distinct from 'active' then raise exception 'Your account must be active to start a practice session.'; end if;

  if exists (
    select 1 from public.task_schedule_completions c
    where c.user_id=v_user_id and c.task_key=v_task_key
      and c.item_key=lower(trim(p_person_key)) and c.schedule_date=v_today
  ) then
    raise exception 'You have already completed this person for the current timetable session.';
  end if;

  insert into public.practice_sessions(user_id,activity_type,profile_name,language,person_key,schedule_date,started_at,expires_at)
  values (v_user_id,p_activity_type,trim(p_profile_name),nullif(trim(coalesce(p_language,'')),''),lower(trim(p_person_key)),v_today,v_started,v_started+interval '3 minutes')
  returning id into v_id;

  return query select v_id,v_started,v_started+interval '3 minutes';
end;
$$;

revoke all on function public.start_practice_session(text,text,text,text) from public,anon;
grant execute on function public.start_practice_session(text,text,text,text) to authenticated;

create or replace function public.claim_practice_session_reward(p_session_id uuid)
returns table(reward_amount numeric,currency text,wallet_type text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.practice_sessions%rowtype;
  v_country text;
  v_currency text;
  v_amount numeric(12,2);
  v_inserted integer;
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;

  select * into v_session from public.practice_sessions
  where id=p_session_id and user_id=auth.uid() for update;

  if not found then raise exception 'Practice session not found.'; end if;
  if v_session.claimed_at is not null then raise exception 'Reward already claimed for this session.'; end if;
  if v_session.schedule_date<>v_today then raise exception 'This practice session belongs to a previous timetable day.'; end if;
  if now()<v_session.started_at+interval '3 minutes' then raise exception 'Your three-minute session is not complete yet.'; end if;
  if v_session.message_count<3 then raise exception 'Please exchange at least three messages before claiming.'; end if;

  if not exists (
    select 1 from public.task_weekly_schedule s
    where s.task_key=v_session.activity_type and s.is_active
      and extract(dow from v_today)::integer=any(s.days_of_week)
  ) then raise exception 'This activity is not scheduled for today.'; end if;

  select p.country,upper(coalesce(p.currency,'KES')) into v_country,v_currency
  from public.profiles p where p.id=auth.uid() and p.account_status='active';
  if v_country is null then raise exception 'Your active profile country is required.'; end if;

  select r.reward_amount into v_amount
  from public.practice_session_rewards r
  where r.activity_type=v_session.activity_type
    and lower(r.country)=lower(v_country) and upper(r.currency)=v_currency and r.is_active=true;

  if v_amount is null or v_amount<=0 then raise exception 'The reward for this practice activity has not been configured by an administrator yet.'; end if;

  insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id)
  values (auth.uid(),v_session.activity_type,v_session.person_key,v_today,'practice_sessions',v_session.id)
  on conflict on constraint task_schedule_completion_unique do nothing;
  get diagnostics v_inserted=row_count;
  if v_inserted=0 then raise exception 'You have already completed this person in the current timetable session.'; end if;

  insert into public.wallet_transactions(user_id,wallet_type,transaction_type,amount,currency,description,reference_id,idempotency_key)
  values (auth.uid(),v_session.activity_type,'practice_reward',v_amount,v_currency,
    initcap(v_session.activity_type)||' three-minute practice reward',v_session.id,'practice_reward:'||v_session.id::text)
  on conflict (idempotency_key) do nothing;
  if not found then raise exception 'Reward already claimed for this session.'; end if;

  insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
  values (auth.uid(),v_session.activity_type,v_amount,v_currency)
  on conflict on constraint wallet_accounts_user_id_wallet_type_key
  do update set balance=public.wallet_accounts.balance+excluded.balance,currency=excluded.currency,updated_at=now();

  update public.practice_sessions set claimed_at=now() where id=v_session.id;
  return query select v_amount,v_currency,v_session.activity_type;
end;
$$;

revoke all on function public.claim_practice_session_reward(uuid) from public,anon;
grant execute on function public.claim_practice_session_reward(uuid) to authenticated;

-- Surveys: one completed five-question survey per scheduled day.
alter table public.survey_sessions add column if not exists schedule_date date;

update public.survey_sessions
set schedule_date=(created_at at time zone 'Africa/Nairobi')::date
where schedule_date is null;

alter table public.survey_sessions
  alter column schedule_date set default ((now() at time zone 'Africa/Nairobi')::date),
  alter column schedule_date set not null;

create index if not exists survey_sessions_user_schedule_idx
  on public.survey_sessions(user_id,schedule_date,status);

create or replace function public.start_survey()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_profile record;
  v_question_ids uuid[];
  v_questions jsonb;
  v_kes_per_unit numeric(16,8);
  v_reward_per_correct numeric(14,2);
  v_session_id uuid;
  v_expires_at timestamptz;
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;

  if not exists (
    select 1 from public.task_weekly_schedule s
    where s.task_key='surveys' and s.is_active
      and extract(dow from v_today)::integer=any(s.days_of_week)
  ) then
    raise exception 'Surveys are not scheduled for today. Please return on the next scheduled day.';
  end if;

  if exists (
    select 1 from public.task_schedule_completions c
    where c.user_id=v_user and c.task_key='surveys'
      and c.item_key='daily-survey' and c.schedule_date=v_today
  ) then
    raise exception 'You have already completed today’s survey. Please return on the next scheduled survey day.';
  end if;

  select p.country,upper(p.currency) as currency,p.account_status into v_profile
  from public.profiles p where p.id=v_user;
  if not found then raise exception 'Member profile not found.'; end if;
  if v_profile.account_status<>'active' then raise exception 'Your account must be active before starting Surveys.'; end if;

  select array_agg(q.id order by q.random_order) into v_question_ids
  from (
    select sq.id,random() as random_order from public.survey_questions sq
    where sq.is_active=true order by random() limit 5
  ) q;
  if coalesce(cardinality(v_question_ids),0)<>5 then raise exception 'The survey question bank is not ready. Please try again later.'; end if;

  select r.kes_per_unit into v_kes_per_unit
  from public.survey_currency_rates r
  where r.currency=v_profile.currency and r.is_active=true;
  if v_kes_per_unit is null or v_kes_per_unit<=0 then raise exception 'Survey rewards are not configured for your currency yet. Please contact support.'; end if;

  v_reward_per_correct:=round(30/v_kes_per_unit,2);
  v_expires_at:=now()+interval '2 minutes';

  update public.survey_sessions set status='abandoned'
  where user_id=v_user and status='in_progress';

  insert into public.survey_sessions(user_id,question_ids,started_at,expires_at,schedule_date)
  values (v_user,v_question_ids,now(),v_expires_at,v_today)
  returning id into v_session_id;

  select jsonb_agg(jsonb_build_object(
    'id',q.id,'question',q.question_text,
    'options',jsonb_build_array(
      jsonb_build_object('key','A','text',q.option_a),
      jsonb_build_object('key','B','text',q.option_b),
      jsonb_build_object('key','C','text',q.option_c),
      jsonb_build_object('key','D','text',q.option_d)
    )
  ) order by array_position(v_question_ids,q.id))
  into v_questions
  from public.survey_questions q where q.id=any(v_question_ids);

  return jsonb_build_object(
    'session_id',v_session_id,'expires_at',v_expires_at,'duration_seconds',120,
    'currency',v_profile.currency,'reward_per_correct',v_reward_per_correct,
    'questions',coalesce(v_questions,'[]'::jsonb)
  );
end;
$$;

create or replace function public.submit_survey(p_session_id uuid,p_answers jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_session public.survey_sessions%rowtype;
  v_question_id uuid;
  v_correct text;
  v_answer text;
  v_score integer:=0;
  v_currency text;
  v_kes_per_unit numeric(16,8);
  v_reward_per_correct numeric(14,2);
  v_reward numeric(14,2);
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_inserted integer;
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;
  if p_answers is null or jsonb_typeof(p_answers)<>'object' then raise exception 'Please submit your selected answers.'; end if;

  select * into v_session from public.survey_sessions s
  where s.id=p_session_id and s.user_id=v_user for update;
  if not found then raise exception 'Survey session not found.'; end if;
  if v_session.status<>'in_progress' or v_session.submitted_at is not null then raise exception 'This survey has already ended.'; end if;
  if now()>=v_session.expires_at then
    update public.survey_sessions set status='expired' where id=v_session.id;
    return jsonb_build_object('status','expired');
  end if;
  if v_session.schedule_date<>v_today then raise exception 'This survey belongs to a previous timetable day.'; end if;
  if not exists (
    select 1 from public.task_weekly_schedule s
    where s.task_key='surveys' and s.is_active
      and extract(dow from v_today)::integer=any(s.days_of_week)
  ) then raise exception 'Surveys are not scheduled for today.'; end if;

  foreach v_question_id in array v_session.question_ids loop
    select q.correct_option into v_correct from public.survey_questions q
    where q.id=v_question_id and q.is_active=true;
    v_answer:=upper(coalesce(p_answers->>v_question_id::text,''));
    if v_answer in ('A','B','C','D') and v_answer=v_correct then v_score:=v_score+1; end if;
  end loop;

  select upper(p.currency) into v_currency from public.profiles p
  where p.id=v_user and p.account_status='active';
  if v_currency is null then raise exception 'Your account must remain active to receive a survey reward.'; end if;

  select r.kes_per_unit into v_kes_per_unit from public.survey_currency_rates r
  where r.currency=v_currency and r.is_active=true;
  if v_kes_per_unit is null or v_kes_per_unit<=0 then raise exception 'Survey rewards are not configured for your currency yet. Please contact support.'; end if;

  v_reward_per_correct:=round(30/v_kes_per_unit,2);
  v_reward:=round(v_score*v_reward_per_correct,2);

  insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id)
  values (v_user,'surveys','daily-survey',v_today,'survey_sessions',v_session.id)
  on conflict on constraint task_schedule_completion_unique do nothing;
  get diagnostics v_inserted=row_count;
  if v_inserted=0 then raise exception 'You have already completed this survey in the current timetable session.'; end if;

  update public.survey_sessions
  set status='submitted',submitted_at=now(),score=v_score,reward_amount=v_reward,currency=v_currency
  where id=v_session.id;

  if v_reward>0 then
    insert into public.wallet_transactions(user_id,wallet_type,transaction_type,amount,currency,description,idempotency_key)
    values (v_user,'surveys','task_reward',v_reward,v_currency,'Timed Surveys reward ('||v_score||' of 5 correct)','survey_reward:'||v_session.id::text)
    on conflict (idempotency_key) do nothing;
    if not found then raise exception 'This survey reward has already been credited.'; end if;

    insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
    values (v_user,'surveys',v_reward,v_currency)
    on conflict on constraint wallet_accounts_user_id_wallet_type_key
    do update set balance=public.wallet_accounts.balance+excluded.balance,currency=excluded.currency,updated_at=now();
  end if;

  return jsonb_build_object(
    'status','submitted','score',v_score,'total_questions',5,
    'reward_amount',v_reward,'currency',v_currency,'reward_per_correct',v_reward_per_correct
  );
end;
$$;

revoke all on function public.start_survey() from public,anon;
revoke all on function public.submit_survey(uuid,jsonb) from public,anon;
grant execute on function public.start_survey() to authenticated;
grant execute on function public.submit_survey(uuid,jsonb) to authenticated;

-- Backfill already-earned completions so members do not repeat an item
-- during the same EAT timetable date immediately after this migration.
insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id,completed_at)
select s.user_id,'app_reviews',s.app_id::text,s.schedule_date,'app_review_submissions',s.id,coalesce(s.claimed_at,s.created_at)
from public.app_review_submissions s
where s.claimed_at is not null
on conflict on constraint task_schedule_completion_unique do nothing;

insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id,completed_at)
select s.user_id,'hotel_reviews',s.hotel_id::text,s.schedule_date,'hotel_review_submissions',s.id,coalesce(s.claimed_at,s.created_at)
from public.hotel_review_submissions s
where s.claimed_at is not null
on conflict on constraint task_schedule_completion_unique do nothing;

insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id,completed_at)
select s.user_id,s.activity_type,s.person_key,s.schedule_date,'practice_sessions',s.id,coalesce(s.claimed_at,s.created_at)
from public.practice_sessions s
where s.claimed_at is not null
on conflict on constraint task_schedule_completion_unique do nothing;

insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id,completed_at)
select s.user_id,'surveys','daily-survey',s.schedule_date,'survey_sessions',s.id,coalesce(s.submitted_at,s.created_at)
from public.survey_sessions s
where s.status='submitted'
on conflict on constraint task_schedule_completion_unique do nothing;
