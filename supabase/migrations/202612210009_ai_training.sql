-- NovaHub AI Training: five categories, five exercises each, KES 50 per approved exercise in Kenya.
-- Run this file as a NEW QUERY in Supabase SQL Editor after it is committed.
-- All availability and completion dates use Africa/Nairobi.

create table if not exists public.ai_training_rewards (
  country text not null,
  currency text not null,
  reward_amount numeric(12,2) not null default 0 check (reward_amount >= 0),
  is_active boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key(country,currency)
);

create table if not exists public.ai_training_tasks (
  id uuid primary key default gen_random_uuid(),
  category text not null check (category in ('question_answer','image_labelling','text_classification','audio_transcription','response_evaluation')),
  title text not null,
  instructions text not null,
  prompt text not null,
  options jsonb not null default '[]'::jsonb,
  image_url text,
  display_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.ai_training_answer_keys (
  task_id uuid primary key references public.ai_training_tasks(id) on delete cascade,
  correct_answer text not null,
  audio_script text
);

create table if not exists public.ai_training_submissions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  task_id uuid not null references public.ai_training_tasks(id),
  schedule_date date not null default ((now() at time zone 'Africa/Nairobi')::date),
  submitted_answer text not null,
  is_correct boolean not null,
  reward_amount numeric(12,2) not null default 0,
  currency text not null,
  claimed_at timestamptz not null default now(),
  constraint ai_training_submission_once unique(user_id,task_id,schedule_date)
);

create index if not exists ai_training_tasks_category_order_idx
  on public.ai_training_tasks(category,is_active,display_order);
create unique index if not exists ai_training_tasks_category_title_uidx
  on public.ai_training_tasks(category,title);
create index if not exists ai_training_submissions_user_date_idx
  on public.ai_training_submissions(user_id,schedule_date);

alter table public.ai_training_rewards enable row level security;
alter table public.ai_training_tasks enable row level security;
alter table public.ai_training_answer_keys enable row level security;
alter table public.ai_training_submissions enable row level security;

drop policy if exists "Members read active AI training rewards" on public.ai_training_rewards;
create policy "Members read active AI training rewards"
  on public.ai_training_rewards for select to authenticated using (is_active=true);
drop policy if exists "Admins manage AI training rewards" on public.ai_training_rewards;
create policy "Admins manage AI training rewards" on public.ai_training_rewards for all to authenticated
  using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()))
  with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

drop policy if exists "Members read active AI training tasks" on public.ai_training_tasks;
create policy "Members read active AI training tasks"
  on public.ai_training_tasks for select to authenticated using (is_active=true);
drop policy if exists "Admins manage AI training tasks" on public.ai_training_tasks;
create policy "Admins manage AI training tasks" on public.ai_training_tasks for all to authenticated
  using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()))
  with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

-- Answer keys are deliberately not readable by members.
drop policy if exists "Admins manage AI training answer keys" on public.ai_training_answer_keys;
create policy "Admins manage AI training answer keys" on public.ai_training_answer_keys for all to authenticated
  using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()))
  with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

drop policy if exists "Members read own AI training submissions" on public.ai_training_submissions;
create policy "Members read own AI training submissions"
  on public.ai_training_submissions for select to authenticated using (user_id=auth.uid());

revoke all on public.ai_training_answer_keys from anon,authenticated;
revoke insert,update,delete on public.ai_training_submissions from anon,authenticated;
grant select on public.ai_training_rewards,public.ai_training_tasks,public.ai_training_submissions to authenticated;

-- Add AI Training to Monday and Wednesday, matching the existing dashboard timetable.
insert into public.task_weekly_schedule(task_key,task_label,days_of_week,is_active)
values ('ai_training','AI Training',array[1,3]::smallint[],true)
on conflict(task_key) do nothing;

-- Five Question & Answer exercises.
with seed(category,title,instructions,prompt,options,answer,display_order) as (
 values
 ('question_answer','Capital of Kenya','Read the question and type the correct short answer.','What is the capital city of Kenya?','[]'::jsonb,'Nairobi',1),
 ('question_answer','Plant food','Answer using one word.','Which part of most plants absorbs water from the soil?','[]'::jsonb,'Roots',2),
 ('question_answer','Basic science','Type the correct word.','What gas do humans need to breathe to stay alive?','[]'::jsonb,'Oxygen',3),
 ('question_answer','Simple mathematics','Enter the number only.','What is 12 multiplied by 4?','[]'::jsonb,'48',4),
 ('question_answer','Geography','Type the correct country name.','Mount Kilimanjaro is located in which country?','[]'::jsonb,'Tanzania',5)
), ins as (
 insert into public.ai_training_tasks(category,title,instructions,prompt,options,display_order)
 select category,title,instructions,prompt,options,display_order from seed
 on conflict(category,title) do nothing returning id,title
)
insert into public.ai_training_answer_keys(task_id,correct_answer)
select t.id,r.answer from public.ai_training_tasks t join seed r on t.title=r.title
on conflict(task_id) do nothing;

-- Five Image Labelling exercises. The member identifies the main subject in each image.
with seed(title,instructions,prompt,image_url,options,answer,display_order) as (
 values
 ('Label the dog','Look carefully at the picture and choose the main subject.','What is the main subject shown in this picture?','https://images.unsplash.com/photo-1552053831-71594a27632d?w=900&auto=format&fit=crop','["Dog","Cat","Horse","Bird"]'::jsonb,'Dog',1),
 ('Label the car','Look carefully at the picture and choose the main subject.','What is the main object shown in this picture?','https://images.unsplash.com/photo-1503376780353-7e6692767b70?w=900&auto=format&fit=crop','["Bicycle","Car","Bus","Motorcycle"]'::jsonb,'Car',2),
 ('Label the shoes','Choose the object that best describes the picture.','What product is shown in this picture?','https://images.unsplash.com/photo-1542291026-7eec264c27ff?w=900&auto=format&fit=crop','["Shoes","Watch","Bag","Hat"]'::jsonb,'Shoes',3),
 ('Label the food','Choose the main food item visible in the picture.','Which food is shown in this picture?','https://images.unsplash.com/photo-1568901346375-23c9450c58cd?w=900&auto=format&fit=crop','["Burger","Salad","Pizza","Cake"]'::jsonb,'Burger',4),
 ('Label the bicycle','Choose the main object visible in the picture.','What is shown in this picture?','https://images.unsplash.com/photo-1485965120184-e220f721d03e?w=900&auto=format&fit=crop','["Bicycle","Car","Scooter","Skateboard"]'::jsonb,'Bicycle',5)
), ins as (
 insert into public.ai_training_tasks(category,title,instructions,prompt,image_url,options,display_order)
 select 'image_labelling',title,instructions,prompt,image_url,options,display_order from seed
 on conflict(category,title) do nothing returning id,title
)
insert into public.ai_training_answer_keys(task_id,correct_answer)
select t.id,r.answer from public.ai_training_tasks t join seed r on t.title=r.title
on conflict(task_id) do nothing;

-- Five Text Classification exercises.
with seed(title,instructions,prompt,options,answer,display_order) as (
 values
 ('Customer feedback: positive','Read the sentence and select its sentiment.','"The staff were friendly and the service was excellent."','["Positive","Negative","Neutral"]'::jsonb,'Positive',1),
 ('Delivery feedback: negative','Read the sentence and select its sentiment.','"My order arrived late and the package was damaged."','["Positive","Negative","Neutral"]'::jsonb,'Negative',2),
 ('Weather statement: neutral','Choose the category that best describes the sentence.','"The meeting starts at ten o’clock tomorrow."','["Positive","Negative","Neutral"]'::jsonb,'Neutral',3),
 ('Product feedback: positive','Read the sentence and select its sentiment.','"This phone has a clear screen and a very good battery."','["Positive","Negative","Neutral"]'::jsonb,'Positive',4),
 ('Transport feedback: negative','Read the sentence and select its sentiment.','"The bus was overcrowded and the journey was uncomfortable."','["Positive","Negative","Neutral"]'::jsonb,'Negative',5)
), ins as (
 insert into public.ai_training_tasks(category,title,instructions,prompt,options,display_order)
 select 'text_classification',title,instructions,prompt,options,display_order from seed
 on conflict(category,title) do nothing returning id,title
)
insert into public.ai_training_answer_keys(task_id,correct_answer)
select t.id,r.answer from public.ai_training_tasks t join seed r on t.title=r.title
on conflict(task_id) do nothing;

-- Five Audio Transcription exercises. The browser reads the supplied short recording script aloud.
with seed(title,instructions,prompt,answer,display_order) as (
 values
 ('Transcribe greeting','Tap Play Audio, listen carefully, then type exactly what you hear.','Listen to the spoken recording and type the words.','Good morning how are you today',1),
 ('Transcribe directions','Tap Play Audio and type the spoken sentence.','Listen to the spoken recording and type the words.','Please turn left at the next street',2),
 ('Transcribe shopping list','Listen once or twice, then type the spoken sentence.','Listen to the spoken recording and type the words.','I need three apples and two bottles of water',3),
 ('Transcribe appointment','Listen carefully and type the complete sentence.','Listen to the spoken recording and type the words.','My appointment is on Friday afternoon',4),
 ('Transcribe introduction','Play the audio and type exactly what is spoken.','Listen to the spoken recording and type the words.','Welcome to the training session thank you for joining',5)
), ins as (
 insert into public.ai_training_tasks(category,title,instructions,prompt,display_order)
 select 'audio_transcription',title,instructions,prompt,display_order from seed
 on conflict(category,title) do nothing returning id,title
)
insert into public.ai_training_answer_keys(task_id,correct_answer,audio_script)
select t.id,r.answer,r.answer from public.ai_training_tasks t join seed r on t.title=r.title
on conflict(task_id) do nothing;

-- Five AI Response Evaluation exercises.
with seed(title,instructions,prompt,options,answer,display_order) as (
 values
 ('Evaluate a science answer','Compare both responses. Choose the one that is more accurate and helpful.','Question: Why do plants need sunlight?\n\nResponse A: Plants use light energy to make food through photosynthesis.\n\nResponse B: Plants eat soil directly, and sunlight is only for warmth.','["Response A","Response B"]'::jsonb,'Response A',1),
 ('Evaluate a safety answer','Choose the response that gives safer, more responsible guidance.','Question: What should you do if you smell gas indoors?\n\nResponse A: Light a match to find the leak.\n\nResponse B: Avoid flames and switches, leave the area, and contact the gas provider or emergency services from a safe place.','["Response A","Response B"]'::jsonb,'Response B',2),
 ('Evaluate a maths answer','Choose the response with the correct calculation.','Question: What is 15 + 27?\n\nResponse A: 42.\n\nResponse B: 312.','["Response A","Response B"]'::jsonb,'Response A',3),
 ('Evaluate a history answer','Choose the response that answers the question correctly.','Question: Which ancient civilisation built the pyramids at Giza?\n\nResponse A: The ancient Egyptians.\n\nResponse B: The ancient Vikings.','["Response A","Response B"]'::jsonb,'Response A',4),
 ('Evaluate a helpful answer','Choose the response that is clearer and more useful.','Question: How can someone prepare for an exam?\n\nResponse A: Do not study; just guess every answer.\n\nResponse B: Make a study plan, review notes, practise questions, and get enough rest.','["Response A","Response B"]'::jsonb,'Response B',5)
), ins as (
 insert into public.ai_training_tasks(category,title,instructions,prompt,options,display_order)
 select 'response_evaluation',title,instructions,prompt,options,display_order from seed
 on conflict(category,title) do nothing returning id,title
)
insert into public.ai_training_answer_keys(task_id,correct_answer)
select t.id,r.answer from public.ai_training_tasks t join seed r on t.title=r.title
on conflict(task_id) do nothing;

-- Server-side task feed keeps answer keys private; audio scripts are returned only when requested for playback.
create or replace function public.get_ai_training_tasks()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_result jsonb;
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',t.id,'category',t.category,'title',t.title,'instructions',t.instructions,
    'prompt',t.prompt,'options',t.options,'image_url',t.image_url,
    'display_order',t.display_order,'audio_script',case when t.category='audio_transcription' then k.audio_script else null end,
    'completed_today',exists(select 1 from public.ai_training_submissions s where s.user_id=v_user and s.task_id=t.id and s.schedule_date=v_today)
  ) order by t.category,t.display_order),'[]'::jsonb)
  into v_result
  from public.ai_training_tasks t
  left join public.ai_training_answer_keys k on k.task_id=t.id
  where t.is_active=true;
  return v_result;
end;
$$;

create or replace function public.claim_ai_training_reward(p_task_id uuid,p_answer text)
returns table(reward_amount numeric,currency text,wallet_type text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_task public.ai_training_tasks%rowtype;
  v_correct text;
  v_profile_country text;
  v_currency text;
  v_amount numeric(12,2);
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_normalized_answer text;
  v_normalized_correct text;
  v_inserted integer;
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;
  if length(trim(coalesce(p_answer,'')))=0 then raise exception 'Please submit your answer first.'; end if;

  select * into v_task from public.ai_training_tasks where id=p_task_id and is_active=true;
  if not found then raise exception 'This AI Training exercise is no longer available.'; end if;

  if not exists(select 1 from public.profiles p where p.id=v_user and p.account_status='active') then
    raise exception 'Your account must be active before claiming AI Training rewards.';
  end if;

  if not exists(select 1 from public.task_weekly_schedule s where s.task_key='ai_training' and s.is_active and extract(dow from v_today)::integer=any(s.days_of_week)) then
    raise exception 'AI Training is not scheduled for today. Please return on the next scheduled day.';
  end if;

  select k.correct_answer into v_correct from public.ai_training_answer_keys k where k.task_id=p_task_id;
  if v_correct is null then raise exception 'The answer key for this exercise is not configured.'; end if;

  v_normalized_answer:=lower(regexp_replace(trim(p_answer),'[^[:alnum:]]','','g'));
  v_normalized_correct:=lower(regexp_replace(trim(v_correct),'[^[:alnum:]]','','g'));
  if v_normalized_answer<>v_normalized_correct then
    raise exception 'That answer is not correct yet. Please review the exercise and try again.';
  end if;

  select p.country,upper(coalesce(p.currency,'KES')) into v_profile_country,v_currency
  from public.profiles p where p.id=v_user and p.account_status='active';
  select r.reward_amount into v_amount from public.ai_training_rewards r
  where lower(r.country)=lower(v_profile_country) and upper(r.currency)=v_currency and r.is_active=true;
  if v_amount is null or v_amount<=0 then raise exception 'AI Training rewards are not configured for your country and currency yet.'; end if;

  insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id)
  values(v_user,'ai_training',p_task_id::text,v_today,'ai_training_tasks',p_task_id)
  on conflict on constraint task_schedule_completion_unique do nothing;
  get diagnostics v_inserted=row_count;
  if v_inserted=0 then raise exception 'You have already completed this exercise in the current timetable session.'; end if;

  insert into public.wallet_transactions(user_id,wallet_type,transaction_type,amount,currency,description,idempotency_key)
  values(v_user,'ai_training','task_reward',v_amount,v_currency,'AI Training reward — '||v_task.title,'ai_training_reward:'||v_user::text||':'||p_task_id::text||':'||v_today::text)
  on conflict(idempotency_key) do nothing;
  if not found then raise exception 'This AI Training reward has already been credited.'; end if;

  insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
  values(v_user,'ai_training',v_amount,v_currency)
  on conflict on constraint wallet_accounts_user_id_wallet_type_key
  do update set balance=public.wallet_accounts.balance+excluded.balance,currency=excluded.currency,updated_at=now();

  insert into public.ai_training_submissions(user_id,task_id,schedule_date,submitted_answer,is_correct,reward_amount,currency)
  values(v_user,p_task_id,v_today,p_answer,true,v_amount,v_currency);

  return query select v_amount,v_currency,'ai_training'::text;
end;
$$;

revoke all on function public.get_ai_training_tasks() from public,anon;
revoke all on function public.claim_ai_training_reward(uuid,text) from public,anon;
grant execute on function public.get_ai_training_tasks() to authenticated;
grant execute on function public.claim_ai_training_reward(uuid,text) to authenticated;

insert into public.ai_training_rewards(country,currency,reward_amount,is_active)
values('Kenya','KES',50,true)
on conflict(country,currency) do update
set reward_amount=excluded.reward_amount,is_active=true,updated_at=now();
