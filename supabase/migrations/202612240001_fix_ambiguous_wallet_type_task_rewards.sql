-- Fix ambiguous wallet_type references in task reward claim functions.
-- These functions return a column named wallet_type, so ON CONFLICT (user_id, wallet_type)
-- can conflict with the PL/pgSQL output variable. Use the table's named unique constraint.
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
  on conflict on constraint wallet_accounts_user_id_wallet_type_key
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
  on conflict on constraint wallet_accounts_user_id_wallet_type_key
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
  on conflict on constraint wallet_accounts_user_id_wallet_type_key
  do update set balance = public.wallet_accounts.balance + excluded.balance,
                currency = excluded.currency,
                updated_at = now();

  update public.app_review_submissions
  set claimed_at = now()
  where id = v_submission.id;

  return query select v_amount, v_currency, 'app_reviews'::text;
end;
$$;
revoke all on function public.claim_practice_session_reward(uuid) from public, anon;
revoke all on function public.claim_hotel_review_reward(uuid) from public, anon;
revoke all on function public.claim_app_review_reward(uuid) from public, anon;
grant execute on function public.claim_practice_session_reward(uuid) to authenticated;
grant execute on function public.claim_hotel_review_reward(uuid) to authenticated;
grant execute on function public.claim_app_review_reward(uuid) to authenticated;
