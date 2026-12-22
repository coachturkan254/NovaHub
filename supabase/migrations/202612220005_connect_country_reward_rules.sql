-- NovaHub: connect country task rewards and sponsor/invitee referral commission rules.
-- Existing validation, schedule checks, idempotency keys and membership reward triggers remain intact.
-- No existing wallet balances or transactions are replayed.

create or replace function public.claim_practice_session_reward(p_session_id uuid)
returns table(reward_amount numeric, currency text, wallet_type text)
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
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;

  select * into v_session
  from public.practice_sessions
  where id = p_session_id and user_id = auth.uid()
  for update;

  if not found then raise exception 'Practice session not found.'; end if;
  if v_session.claimed_at is not null then raise exception 'Reward already claimed for this session.'; end if;
  if now() < v_session.started_at + interval '3 minutes' then raise exception 'Your three-minute session is not complete yet.'; end if;
  if v_session.message_count < 3 then raise exception 'Please exchange at least three messages before claiming.'; end if;

  select p.country, upper(coalesce(p.currency, 'KES'))
  into v_country, v_currency
  from public.profiles p
  where p.id = auth.uid() and p.account_status = 'active';

  if v_country is null then raise exception 'Your active profile country is required.'; end if;

  select r.reward_amount into v_amount
  from public.country_task_reward_rules r
  where r.task_key = v_session.activity_type
    and lower(r.country) = lower(v_country)
    and upper(r.currency) = v_currency
    and r.is_enabled = true;

  if v_amount is null or v_amount <= 0 then
    raise exception 'The reward for this practice activity has not been configured by an administrator yet.';
  end if;

  insert into public.wallet_transactions(
    user_id, wallet_type, transaction_type, amount, currency,
    description, reference_id, idempotency_key
  )
  values (
    auth.uid(), v_session.activity_type, 'practice_reward', v_amount, v_currency,
    initcap(v_session.activity_type) || ' three-minute practice reward',
    v_session.id, 'practice_reward:' || v_session.id::text
  )
  on conflict (idempotency_key) do nothing;

  get diagnostics v_inserted = row_count;

  if v_inserted = 0 then
    raise exception 'Reward already claimed for this session.';
  end if;

  insert into public.wallet_accounts(user_id, wallet_type, balance, currency)
  values (auth.uid(), v_session.activity_type, v_amount, v_currency)
  on conflict (user_id, wallet_type)
  do update set balance = public.wallet_accounts.balance + excluded.balance,
                currency = excluded.currency,
                updated_at = now();

  update public.practice_sessions set claimed_at = now() where id = v_session.id;

  return query select v_amount, v_currency, v_session.activity_type;
end;
$$;

create or replace function public.claim_hotel_review_reward(p_submission_id uuid)
returns table(reward_amount numeric, currency text, wallet_type text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_submission public.hotel_review_submissions%rowtype;
  v_country text;
  v_currency text;
  v_amount numeric(12,2);
  v_words integer;
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;

  select * into v_submission
  from public.hotel_review_submissions
  where id = p_submission_id and user_id = auth.uid()
  for update;

  if not found then raise exception 'Hotel review submission not found.'; end if;
  if v_submission.claimed_at is not null then raise exception 'Reward already claimed for this hotel review.'; end if;

  v_words := cardinality(regexp_split_to_array(trim(v_submission.review_text), E'\\s+'));
  if v_words < 50 then raise exception 'Please write at least 50 words before claiming your reward.'; end if;

  select p.country, upper(coalesce(p.currency,'KES'))
    into v_country, v_currency
  from public.profiles p
  where p.id = auth.uid() and p.account_status = 'active';

  if v_country is null then
    raise exception 'Your account must be active to claim a reward.';
  end if;

  select r.reward_amount into v_amount
  from public.country_task_reward_rules r
  where lower(r.country) = lower(v_country)
    and upper(r.currency) = v_currency
    and r.task_key = 'hotel_reviews'
    and r.is_enabled = true;

  if v_amount is null or v_amount <= 0 then
    raise exception 'Hotel Reviews rewards are not configured for your country and currency.';
  end if;

  insert into public.wallet_transactions(
    user_id, wallet_type, transaction_type, amount, currency,
    description, idempotency_key
  )
  values (
    auth.uid(), 'hotel_reviews', 'task_reward', v_amount, v_currency,
    'Hotel review writing reward',
    'hotel_review_reward:' || v_submission.id::text
  )
  on conflict (idempotency_key) do nothing;

  if not found then raise exception 'Reward already claimed for this hotel review.'; end if;

  insert into public.wallet_accounts(user_id, wallet_type, balance, currency)
  values (auth.uid(), 'hotel_reviews', v_amount, v_currency)
  on conflict (user_id, wallet_type)
  do update set balance = public.wallet_accounts.balance + excluded.balance,
                currency = excluded.currency,
                updated_at = now();

  update public.hotel_review_submissions
  set claimed_at = now()
  where id = v_submission.id;

  return query select v_amount, v_currency, 'hotel_reviews'::text;
end;
$$;

create or replace function public.claim_app_review_reward(p_submission_id uuid)
returns table(reward_amount numeric, currency text, wallet_type text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_submission public.app_review_submissions%rowtype;
  v_country text;
  v_amount numeric(12,2);
  v_currency text;
  v_words integer;
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;

  select * into v_submission
  from public.app_review_submissions
  where id = p_submission_id and user_id = auth.uid()
  for update;

  if not found then raise exception 'App review submission not found.'; end if;
  if v_submission.claimed_at is not null then raise exception 'Reward already claimed for this app.'; end if;

  v_words := cardinality(regexp_split_to_array(trim(v_submission.review_text), E'\\s+'));
  if v_words < 30 then raise exception 'Please write at least 30 words before claiming your reward.'; end if;

  select p.country, upper(coalesce(p.currency,'KES'))
    into v_country, v_currency
  from public.profiles p
  where p.id = auth.uid() and p.account_status = 'active';

  if v_country is null then
    raise exception 'Your account must be active to claim a reward.';
  end if;

  select r.reward_amount into v_amount
  from public.country_task_reward_rules r
  where lower(r.country) = lower(v_country)
    and upper(r.currency) = v_currency
    and r.task_key = 'app_reviews'
    and r.is_enabled = true;

  if v_amount is null or v_amount <= 0 then
    raise exception 'App Reviews rewards are not configured for your country and currency.';
  end if;

  insert into public.wallet_transactions(
    user_id, wallet_type, transaction_type, amount, currency,
    description, idempotency_key
  )
  values (
    auth.uid(), 'app_reviews', 'task_reward', v_amount, v_currency,
    'App review writing reward',
    'app_review_reward:' || v_submission.id::text
  )
  on conflict (idempotency_key) do nothing;

  if not found then raise exception 'Reward already claimed for this app.'; end if;

  insert into public.wallet_accounts(user_id, wallet_type, balance, currency)
  values (auth.uid(), 'app_reviews', v_amount, v_currency)
  on conflict (user_id, wallet_type)
  do update set balance = public.wallet_accounts.balance + excluded.balance,
                currency = excluded.currency,
                updated_at = now();

  update public.app_review_submissions
  set claimed_at = now()
  where id = v_submission.id;

  return query select v_amount, v_currency, 'app_reviews'::text;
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
  v_country text;
  v_currency text;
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

  select p.country, upper(p.currency)
    into v_country, v_currency
  from public.profiles p
  where p.id=v_user and p.account_status='active';

  if v_currency is null or v_country is null then
    raise exception 'Your account must remain active to receive a survey reward.';
  end if;

  select r.reward_amount into v_reward_per_correct
  from public.country_task_reward_rules r
  where lower(r.country)=lower(v_country)
    and upper(r.currency)=v_currency
    and r.task_key='surveys'
    and r.is_enabled=true;

  if v_reward_per_correct is null or v_reward_per_correct <= 0 then
    raise exception 'Survey rewards are not configured for your country and currency yet.';
  end if;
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
  from public.country_task_reward_rules r
  where r.task_key=v_session.task_key
    and lower(r.country)=lower(v_profile.country)
    and upper(r.currency)=v_profile.currency
    and r.is_enabled=true;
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

create or replace function public.claim_writing_blog_reward(p_submission_id uuid)
returns table(reward_amount numeric,currency text,wallet_type text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_submission public.writing_blog_submissions%rowtype;
  v_country text;
  v_currency text;
  v_amount numeric(12,2);
  v_words integer;
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_inserted integer;
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;

  select * into v_submission
  from public.writing_blog_submissions
  where id=p_submission_id and user_id=auth.uid()
  for update;

  if not found then raise exception 'Blog submission not found.'; end if;
  if v_submission.claimed_at is not null then raise exception 'This blog reward has already been claimed.'; end if;
  if v_submission.schedule_date<>v_today then raise exception 'This blog belongs to a previous timetable session. Please continue on the next scheduled day.'; end if;

  if not exists (
    select 1 from public.task_weekly_schedule s
    where s.task_key='writing_blogging' and s.is_active
      and extract(dow from v_today)::integer=any(s.days_of_week)
  ) then
    raise exception 'Writing & Blogging is not scheduled for today. Please return on the next scheduled day.';
  end if;

  v_words := case
    when length(trim(coalesce(v_submission.blog_text,'')))=0 then 0
    else cardinality(regexp_split_to_array(trim(v_submission.blog_text), E'\\s+'))
  end;
  if v_words<200 then raise exception 'Please write at least 200 words before claiming this blog reward.'; end if;

  select p.country,upper(coalesce(p.currency,'KES'))
    into v_country,v_currency
  from public.profiles p
  where p.id=auth.uid() and p.account_status='active';

  if v_country is null then raise exception 'Your account must be active to claim a writing reward.'; end if;

  select r.reward_amount into v_amount
  from public.country_task_reward_rules r
  where lower(r.country)=lower(v_country)
    and upper(r.currency)=v_currency
    and r.task_key='writing_blogging'
    and r.is_enabled=true;

  if v_amount is null or v_amount<=0 then
    raise exception 'Writing & Blogging rewards are not configured for your country and currency yet.';
  end if;

  insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id)
  values (auth.uid(),'writing_blogging','blog-'||v_submission.slot_number::text,v_today,'writing_blog_submissions',v_submission.id)
  on conflict on constraint task_schedule_completion_unique do nothing;
  get diagnostics v_inserted=row_count;
  if v_inserted=0 then raise exception 'You have already completed this blog in the current timetable session.'; end if;

  insert into public.wallet_transactions(user_id,wallet_type,transaction_type,amount,currency,description,idempotency_key)
  values (auth.uid(),'writing_blogging','task_reward',v_amount,v_currency,
    'Writing & Blogging reward — Blog '||v_submission.slot_number,
    'writing_blog_reward:'||v_submission.id::text)
  on conflict (idempotency_key) do nothing;
  if not found then raise exception 'This blog reward has already been credited.'; end if;

  insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
  values (auth.uid(),'writing_blogging',v_amount,v_currency)
  on conflict on constraint wallet_accounts_user_id_wallet_type_key
  do update set balance=public.wallet_accounts.balance+excluded.balance,
                currency=excluded.currency,updated_at=now();

  update public.writing_blog_submissions
  set claimed_at=now(),updated_at=now()
  where id=v_submission.id;

  return query select v_amount,v_currency,'writing_blogging'::text;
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
  select r.reward_amount into v_amount from public.country_task_reward_rules r
  where lower(r.country)=lower(v_profile_country)
    and upper(r.currency)=v_currency
    and r.task_key='ai_training'
    and r.is_enabled=true;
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

create or replace function public.admin_activate_account(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
    v_profile public.profiles%rowtype;
    v_sponsor public.profiles%rowtype;
    v_recipient_id uuid;
    v_level integer;
    v_reward_key text;
    v_amount numeric(12,2);
    v_currency text;
    v_inserted_id uuid;
    v_commissions_credited integer := 0;
    v_level1_amount numeric(12,2) := 0;
    v_level2_amount numeric(12,2) := 0;
    v_level3_amount numeric(12,2) := 0;
    v_reward_enabled boolean := false;
    v_level1_currency text;
    v_wallet_currency text;
    v_wallet_balance numeric(18,2);
begin
    if not exists (
        select 1 from public.admin_users where user_id = auth.uid()
    ) then
        raise exception 'Administrator access required';
    end if;

    select * into v_profile
    from public.profiles
    where id = p_user_id
    for update;

    if not found then raise exception 'Account not found'; end if;
    if v_profile.id = auth.uid() then raise exception 'You cannot activate your own account'; end if;
    if v_profile.account_status <> 'pending' then raise exception 'Only pending accounts can be activated'; end if;

    v_recipient_id := v_profile.referred_by;

    for v_level in 1..3 loop
        exit when v_recipient_id is null;

        select * into v_sponsor
        from public.profiles
        where id = v_recipient_id;

        if not found then
            exit;
        end if;

        -- Select by sponsor country AND invited member country.
        -- Each sponsor receives commission in their own currency.
        select
            case v_level
                when 1 then r.level1_amount
                when 2 then r.level2_amount
                else r.level3_amount
            end,
            upper(r.sponsor_currency),
            r.is_enabled
          into v_amount, v_currency, v_reward_enabled
        from public.country_referral_commissions r
        where lower(trim(r.sponsor_country)) = lower(trim(v_sponsor.country))
          and lower(trim(r.invited_country)) = lower(trim(v_profile.country))
        limit 1;

        if v_level = 1 then
            v_level1_currency := v_currency;
        end if;

        if found
           and coalesce(v_reward_enabled,false)
           and v_amount > 0 then

            if upper(coalesce(v_sponsor.currency,'')) <> v_currency then
                raise exception 'Sponsor currency mismatch for %. Expected %, profile has %.',
                    v_sponsor.username, v_currency, v_sponsor.currency;
            end if;

            select upper(w.currency), w.balance
              into v_wallet_currency, v_wallet_balance
            from public.wallet_accounts w
            where w.user_id = v_recipient_id
              and w.wallet_type = 'affiliate'
            for update;

            if found and v_wallet_currency <> v_currency
               and coalesce(v_wallet_balance,0) <> 0 then
                raise exception 'Affiliate wallet currency mismatch for %. Existing wallet: %, sponsor currency: %. Resolve the existing wallet before activation.',
                    v_sponsor.username, v_wallet_currency, v_currency;
            end if;

            insert into public.wallet_transactions (
                user_id, wallet_type, transaction_type, amount, currency,
                description, reference_id, idempotency_key
            )
            values (
                v_recipient_id, 'affiliate', 'referral_reward', v_amount, v_currency,
                'Level ' || v_level || ' referral commission for inviting ' || v_profile.username,
                v_profile.id,
                case
                    when v_level = 1 then 'referral_reward:' || v_profile.id::text
                    else 'referral_reward_level' || v_level || ':' || v_profile.id::text
                end
            )
            on conflict (idempotency_key) do nothing
            returning id into v_inserted_id;

            if v_inserted_id is not null then
                insert into public.wallet_accounts (
                    user_id, wallet_type, balance, currency, updated_at
                )
                values (
                    v_recipient_id, 'affiliate', v_amount, v_currency, now()
                )
                on conflict (user_id, wallet_type)
                do update set
                    balance = public.wallet_accounts.balance + excluded.balance,
                    currency = excluded.currency,
                    updated_at = now();

                v_commissions_credited := v_commissions_credited + 1;
            end if;
        end if;

        if v_level = 1 then v_level1_amount := coalesce(v_amount,0); end if;
        if v_level = 2 then v_level2_amount := coalesce(v_amount,0); end if;
        if v_level = 3 then v_level3_amount := coalesce(v_amount,0); end if;

        select p.referred_by into v_recipient_id
        from public.profiles p
        where p.id = v_recipient_id;
    end loop;

    perform pg_catalog.set_config(
        'novaearn.account_status_change', 'authorized', true
    );

    update public.profiles
    set account_status = 'active'
    where id = p_user_id;

    return jsonb_build_object(
        'success', true,
        'username', v_profile.username,
        'account_status', 'active',
        'commissions_credited', v_commissions_credited,
        'level1_reward_amount', v_level1_amount,
        'level2_reward_amount', v_level2_amount,
        'level3_reward_amount', v_level3_amount,
        'reward_currency', v_level1_currency
    );
end;
$function$;



-- Admin: add a country and seed all nine task reward rows as disabled.
create or replace function public.admin_add_country_task_reward_rules(
    p_country text,
    p_currency text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
    v_task_key text;
begin
    if not public.is_novahub_admin() then
        raise exception 'Admin access required';
    end if;

    if trim(coalesce(p_country,'')) = ''
       or trim(coalesce(p_currency,'')) = '' then
        raise exception 'Country and currency are required';
    end if;

    foreach v_task_key in array array[
        'chatting','teaching','surveys','tiktok','youtube',
        'hotel_reviews','app_reviews','writing_blogging','ai_training'
    ] loop
        insert into public.country_task_reward_rules
            (country,currency,task_key,reward_amount,is_enabled,updated_at,updated_by)
        values
            (trim(p_country),upper(trim(p_currency)),v_task_key,0,false,now(),auth.uid())
        on conflict (country,task_key) do nothing;
    end loop;
end;
$$;

grant execute on function public.admin_add_country_task_reward_rules(text,text)
to authenticated;

