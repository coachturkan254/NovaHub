-- NovaHub timed Surveys: five simple MCQs, 2-minute timer, server-side scoring and local-currency rewards.
-- Kenya baseline: KES 30 per correct answer. Other currencies use editable KES-per-unit rates.
-- Run as a NEW QUERY in Supabase SQL Editor.

create table if not exists public.survey_questions (
  id uuid primary key default gen_random_uuid(),
  question_text text not null unique,
  option_a text not null,
  option_b text not null,
  option_c text not null,
  option_d text not null,
  correct_option text not null check (correct_option in ('A','B','C','D')),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.survey_currency_rates (
  currency text primary key,
  kes_per_unit numeric(16,8) not null check (kes_per_unit > 0),
  is_active boolean not null default true,
  rate_updated_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.survey_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  question_ids uuid[] not null,
  started_at timestamptz not null default now(),
  expires_at timestamptz not null,
  submitted_at timestamptz,
  status text not null default 'in_progress'
    check (status in ('in_progress','submitted','expired','abandoned')),
  score integer check (score between 0 and 5),
  reward_amount numeric(14,2) not null default 0,
  currency text,
  created_at timestamptz not null default now()
);

create index if not exists survey_sessions_user_created_idx
  on public.survey_sessions(user_id, created_at desc);

alter table public.survey_questions enable row level security;
alter table public.survey_currency_rates enable row level security;
alter table public.survey_sessions enable row level security;

drop policy if exists "Admins manage survey questions" on public.survey_questions;
create policy "Admins manage survey questions"
  on public.survey_questions for all to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

drop policy if exists "Admins manage survey currency rates" on public.survey_currency_rates;
create policy "Admins manage survey currency rates"
  on public.survey_currency_rates for all to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

drop policy if exists "Members read their own survey sessions" on public.survey_sessions;
create policy "Members read their own survey sessions"
  on public.survey_sessions for select to authenticated
  using (user_id = auth.uid());

drop policy if exists "Admins read all survey sessions" on public.survey_sessions;
create policy "Admins read all survey sessions"
  on public.survey_sessions for select to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

-- Rates are editable by admins. Values are reference mid-market rates, not guaranteed payout-provider rates.
insert into public.survey_currency_rates(currency,kes_per_unit) values
 ('KES',1.00000000),
 ('XAF',0.21200000), ('XOF',0.21800000),
 ('USD',130.40000000), ('EUR',139.10000000), ('GBP',166.54000000),
 ('NGN',0.08683420), ('GHS',10.83000000), ('UGX',0.02600000),
 ('TZS',0.04720000), ('RWF',0.08730000), ('ZAR',7.34500000),
 ('BWP',8.85000000), ('ZMW',5.93000000), ('MWK',0.07470000),
 ('INR',1.41100000), ('JPY',0.80570000), ('CAD',90.40000000),
 ('AUD',84.25000000), ('AED',35.50000000), ('SAR',34.76000000),
 ('CNY',19.48000000), ('CHF',150.62000000), ('SGD',100.28000000),
 ('HKD',16.62000000), ('EGP',2.40000000), ('PHP',2.20000000),
 ('PKR',0.47000000), ('BDT',1.05000000), ('BRL',23.70000000),
 ('MXN',6.60000000), ('NOK',11.90000000), ('SEK',12.41000000),
 ('NZD',75.50000000), ('QAR',35.76000000), ('BIF',0.04330000),
 ('SSP',0.02100000), ('SDG',0.25500000)
on conflict (currency) do update
set kes_per_unit = excluded.kes_per_unit,
    is_active = true,
    rate_updated_at = now(),
    updated_at = now();

insert into public.survey_questions
(question_text,option_a,option_b,option_c,option_d,correct_option)
values
('What is the usual colour of healthy grass?','Blue','Green','Black','Purple','B'),
('From which direction does the sun rise?','West','North','East','South','C'),
('How many days are there in a week?','Five','Six','Seven','Eight','C'),
('What is 2 + 2?','Three','Four','Five','Six','B'),
('Which animal is commonly known for barking?','Cat','Cow','Dog','Goat','C'),
('What colour is a ripe banana usually?','Yellow','Blue','Pink','Black','A'),
('How many legs does a typical spider have?','Six','Eight','Ten','Four','B'),
('Which of these is a fruit?','Stone','Apple','Chair','Shoe','B'),
('What do bees make?','Bread','Milk','Honey','Rice','C'),
('Which planet do people live on?','Mars','Venus','Earth','Jupiter','C'),
('What is the opposite of hot?','Warm','Cold','Bright','Dry','B'),
('How many months are in one year?','Ten','Eleven','Twelve','Thirteen','C'),
('Which colour is a clear daytime sky often?','Blue','Orange','Black','Brown','A'),
('Which animal gives us wool?','Sheep','Lion','Crocodile','Eagle','A'),
('What do people use to tell the time?','Plate','Clock','Pillow','Cup','B'),
('Which shape has three sides?','Square','Circle','Triangle','Rectangle','C'),
('What is frozen water called?','Steam','Ice','Smoke','Sand','B'),
('Which body part is used for seeing?','Ears','Hands','Eyes','Feet','C'),
('Which one is a means of transport?','Bicycle','Spoon','Book','Pencil','A'),
('What is the first letter of the English alphabet?','B','C','A','D','C'),
('Which meal is commonly eaten in the morning?','Breakfast','Dinner','Supper','Midnight snack','A'),
('What do plants need from sunlight to grow?','Light','Plastic','Metal','Soap','A'),
('Which animal is known for giving us milk?','Cow','Tiger','Snake','Fox','A'),
('How many wheels does a common bicycle have?','One','Two','Three','Four','B'),
('What is the capital city of Kenya?','Mombasa','Kisumu','Nairobi','Nakuru','C'),
('Which season is usually associated with falling leaves in many countries?','Autumn','Summer','Spring','Monsoon','A'),
('What is the colour of most school buses in the United States?','Green','Yellow','Purple','White','B'),
('Which object is used to write on paper?','Pencil','Fork','Comb','Plate','A'),
('Which bird is often associated with saying “hoot”?','Duck','Owl','Chicken','Pigeon','B'),
('How many hours are in one day?','12','18','24','30','C')
on conflict (question_text) do update
set option_a=excluded.option_a,
    option_b=excluded.option_b,
    option_c=excluded.option_c,
    option_d=excluded.option_d,
    correct_option=excluded.correct_option,
    is_active=true;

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
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;

  select p.country, upper(p.currency) as currency, p.account_status
    into v_profile
  from public.profiles p
  where p.id = v_user;

  if not found then raise exception 'Member profile not found.'; end if;
  if v_profile.account_status <> 'active' then
    raise exception 'Your account must be active before starting Surveys.';
  end if;

  select array_agg(q.id order by q.random_order)
    into v_question_ids
  from (
    select sq.id, random() as random_order
    from public.survey_questions sq
    where sq.is_active = true
    order by random()
    limit 5
  ) q;

  if coalesce(cardinality(v_question_ids),0) <> 5 then
    raise exception 'The survey question bank is not ready. Please try again later.';
  end if;

  select r.kes_per_unit into v_kes_per_unit
  from public.survey_currency_rates r
  where r.currency = v_profile.currency and r.is_active = true;

  if v_kes_per_unit is null or v_kes_per_unit <= 0 then
    raise exception 'Survey rewards are not configured for your currency yet. Please contact support.';
  end if;

  v_reward_per_correct := round(30 / v_kes_per_unit, 2);
  v_expires_at := now() + interval '2 minutes';

  update public.survey_sessions
  set status='abandoned'
  where user_id=v_user and status='in_progress';

  insert into public.survey_sessions(user_id,question_ids,started_at,expires_at)
  values (v_user,v_question_ids,now(),v_expires_at)
  returning id into v_session_id;

  select jsonb_agg(
    jsonb_build_object(
      'id',q.id,
      'question',q.question_text,
      'options',jsonb_build_array(
        jsonb_build_object('key','A','text',q.option_a),
        jsonb_build_object('key','B','text',q.option_b),
        jsonb_build_object('key','C','text',q.option_c),
        jsonb_build_object('key','D','text',q.option_d)
      )
    ) order by array_position(v_question_ids,q.id)
  )
  into v_questions
  from public.survey_questions q
  where q.id = any(v_question_ids);

  return jsonb_build_object(
    'session_id',v_session_id,
    'expires_at',v_expires_at,
    'duration_seconds',120,
    'currency',v_profile.currency,
    'reward_per_correct',v_reward_per_correct,
    'questions',coalesce(v_questions,'[]'::jsonb)
  );
end;
$$;

create or replace function public.submit_survey(
  p_session_id uuid,
  p_answers jsonb
)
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
  v_score integer := 0;
  v_currency text;
  v_kes_per_unit numeric(16,8);
  v_reward_per_correct numeric(14,2);
  v_reward numeric(14,2);
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;
  if p_answers is null or jsonb_typeof(p_answers) <> 'object' then
    raise exception 'Please submit your selected answers.';
  end if;

  select * into v_session
  from public.survey_sessions s
  where s.id=p_session_id and s.user_id=v_user
  for update;

  if not found then raise exception 'Survey session not found.'; end if;
  if v_session.status <> 'in_progress' or v_session.submitted_at is not null then
    raise exception 'This survey has already ended.';
  end if;

  if now() >= v_session.expires_at then
    update public.survey_sessions set status='expired' where id=v_session.id;
    return jsonb_build_object('status','expired');
  end if;

  foreach v_question_id in array v_session.question_ids loop
    select q.correct_option into v_correct
    from public.survey_questions q
    where q.id=v_question_id and q.is_active=true;

    v_answer := upper(coalesce(p_answers ->> v_question_id::text,''));
    if v_answer in ('A','B','C','D') and v_answer=v_correct then
      v_score := v_score + 1;
    end if;
  end loop;

  select upper(p.currency) into v_currency
  from public.profiles p
  where p.id=v_user and p.account_status='active';

  if v_currency is null then raise exception 'Your account must remain active to receive a survey reward.'; end if;

  select r.kes_per_unit into v_kes_per_unit
  from public.survey_currency_rates r
  where r.currency=v_currency and r.is_active=true;

  if v_kes_per_unit is null or v_kes_per_unit <= 0 then
    raise exception 'Survey rewards are not configured for your currency yet. Please contact support.';
  end if;

  v_reward_per_correct := round(30 / v_kes_per_unit,2);
  v_reward := round(v_score * v_reward_per_correct,2);

  update public.survey_sessions
  set status='submitted',
      submitted_at=now(),
      score=v_score,
      reward_amount=v_reward,
      currency=v_currency
  where id=v_session.id;

  if v_reward > 0 then
    insert into public.wallet_transactions(
      user_id,wallet_type,transaction_type,amount,currency,description,idempotency_key
    )
    values (
      v_user,'surveys','task_reward',v_reward,v_currency,
      'Timed Surveys reward ('||v_score||' of 5 correct)',
      'survey_reward:'||v_session.id::text
    )
    on conflict (idempotency_key) do nothing;

    if not found then raise exception 'This survey reward has already been credited.'; end if;

    insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
    values (v_user,'surveys',v_reward,v_currency)
    on conflict on constraint wallet_accounts_user_id_wallet_type_key
    do update set balance=public.wallet_accounts.balance+excluded.balance,
                  currency=excluded.currency,
                  updated_at=now();
  end if;

  return jsonb_build_object(
    'status','submitted',
    'score',v_score,
    'total_questions',5,
    'reward_amount',v_reward,
    'currency',v_currency,
    'reward_per_correct',v_reward_per_correct
  );
end;
$$;

revoke all on function public.start_survey() from public, anon;
revoke all on function public.submit_survey(uuid,jsonb) from public, anon;
grant execute on function public.start_survey() to authenticated;
grant execute on function public.submit_survey(uuid,jsonb) to authenticated;
