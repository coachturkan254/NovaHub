-- NovaHub Chatting and Teaching practice sessions
-- Run this migration once in the Supabase SQL Editor.

create table if not exists public.practice_session_rewards (
  activity_type text not null check (activity_type in ('chatting','teaching')),
  country text not null,
  currency text not null,
  reward_amount numeric(12,2) not null default 0 check (reward_amount >= 0),
  is_active boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (activity_type, country, currency)
);

create table if not exists public.practice_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  activity_type text not null check (activity_type in ('chatting','teaching')),
  profile_name text not null,
  language text,
  started_at timestamptz not null default now(),
  expires_at timestamptz not null,
  message_count integer not null default 0 check (message_count >= 0),
  claimed_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists practice_sessions_user_created_idx
  on public.practice_sessions(user_id, created_at desc);

alter table public.practice_session_rewards enable row level security;
alter table public.practice_sessions enable row level security;

drop policy if exists "Members can read active practice rewards" on public.practice_session_rewards;
create policy "Members can read active practice rewards"
  on public.practice_session_rewards for select to authenticated
  using (is_active = true);

drop policy if exists "Admins can manage practice rewards" on public.practice_session_rewards;
create policy "Admins can manage practice rewards"
  on public.practice_session_rewards for all to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

drop policy if exists "Members can read their practice sessions" on public.practice_sessions;
create policy "Members can read their practice sessions"
  on public.practice_sessions for select to authenticated
  using (user_id = auth.uid());

create or replace function public.start_practice_session(
  p_activity_type text,
  p_profile_name text,
  p_language text default null
)
returns table(session_id uuid, started_at timestamptz, expires_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_status text;
  v_id uuid;
  v_started timestamptz := now();
begin
  if v_user_id is null then raise exception 'Please sign in again.'; end if;
  if p_activity_type not in ('chatting','teaching') then raise exception 'Invalid practice type.'; end if;
  if length(trim(coalesce(p_profile_name,''))) = 0 or length(p_profile_name) > 100 then
    raise exception 'Invalid practice profile.';
  end if;

  select p.account_status into v_status
  from public.profiles p where p.id = v_user_id;

  if v_status is distinct from 'active' then
    raise exception 'Your account must be active to start a practice session.';
  end if;

  insert into public.practice_sessions(user_id, activity_type, profile_name, language, started_at, expires_at)
  values (v_user_id, p_activity_type, trim(p_profile_name), nullif(trim(coalesce(p_language,'')),''), v_started, v_started + interval '3 minutes')
  returning id into v_id;

  return query select v_id, v_started, v_started + interval '3 minutes';
end;
$$;

create or replace function public.record_practice_message(p_session_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare v_count integer;
begin
  update public.practice_sessions
  set message_count = message_count + 1
  where id = p_session_id
    and claimed_at is null
    and now() < expires_at
  returning message_count into v_count;

  if v_count is null then raise exception 'This practice session has expired or is no longer active.'; end if;
  return v_count;
end;
$$;

revoke all on function public.record_practice_message(uuid) from public, anon, authenticated;
grant execute on function public.record_practice_message(uuid) to service_role;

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
  from public.practice_session_rewards r
  where r.activity_type = v_session.activity_type
    and lower(r.country) = lower(v_country)
    and upper(r.currency) = v_currency
    and r.is_active = true;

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

revoke all on function public.start_practice_session(text,text,text) from public, anon;
grant execute on function public.start_practice_session(text,text,text) to authenticated;

revoke all on function public.claim_practice_session_reward(uuid) from public, anon;
grant execute on function public.claim_practice_session_reward(uuid) to authenticated;
