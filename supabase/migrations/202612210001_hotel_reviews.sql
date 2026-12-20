-- NovaHub Hotel Reviews: 50-word submission unlocks an immediate reward claim.
-- Run this as a NEW QUERY in Supabase SQL Editor.

create table if not exists public.hotel_review_hotels (
  id uuid primary key default gen_random_uuid(),
  hotel_name text not null,
  location text not null,
  description text not null,
  image_url text,
  is_active boolean not null default true,
  display_order integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.hotel_review_rewards (
  country text not null,
  currency text not null,
  reward_amount numeric(12,2) not null default 0 check (reward_amount >= 0),
  is_active boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (country, currency)
);

create table if not exists public.hotel_review_submissions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  hotel_id uuid not null references public.hotel_review_hotels(id),
  rating integer check (rating between 1 and 5),
  review_text text not null,
  claimed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id, hotel_id),
  constraint hotel_review_minimum_text check (length(trim(review_text)) > 0)
);

create index if not exists hotel_review_submissions_user_idx
  on public.hotel_review_submissions(user_id, created_at desc);

alter table public.hotel_review_hotels enable row level security;
alter table public.hotel_review_rewards enable row level security;
alter table public.hotel_review_submissions enable row level security;

drop policy if exists "Members can read active hotel listings" on public.hotel_review_hotels;
create policy "Members can read active hotel listings"
  on public.hotel_review_hotels for select to authenticated using (is_active = true);

drop policy if exists "Admins can manage hotel listings" on public.hotel_review_hotels;
create policy "Admins can manage hotel listings"
  on public.hotel_review_hotels for all to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

drop policy if exists "Members can read active hotel rewards" on public.hotel_review_rewards;
create policy "Members can read active hotel rewards"
  on public.hotel_review_rewards for select to authenticated using (is_active = true);

drop policy if exists "Admins can manage hotel rewards" on public.hotel_review_rewards;
create policy "Admins can manage hotel rewards"
  on public.hotel_review_rewards for all to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

drop policy if exists "Members can read their hotel submissions" on public.hotel_review_submissions;
create policy "Members can read their hotel submissions"
  on public.hotel_review_submissions for select to authenticated using (user_id = auth.uid());

drop policy if exists "Members can create their hotel submissions" on public.hotel_review_submissions;
create policy "Members can create their hotel submissions"
  on public.hotel_review_submissions for insert to authenticated
  with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.profiles p
      where p.id = auth.uid() and p.account_status = 'active'
    )
    and exists (
      select 1 from public.hotel_review_hotels h
      where h.id = hotel_id and h.is_active = true
    )
  );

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

  select p.country, upper(coalesce(p.currency, 'KES'))
  into v_country, v_currency
  from public.profiles p
  where p.id = auth.uid() and p.account_status = 'active';

  if v_country is null then raise exception 'Your active profile country is required.'; end if;

  select r.reward_amount into v_amount
  from public.hotel_review_rewards r
  where lower(r.country) = lower(v_country)
    and upper(r.currency) = v_currency
    and r.is_active = true;

  if v_amount is null or v_amount <= 0 then
    raise exception 'Hotel Reviews rewards have not yet been configured for your country.';
  end if;

  insert into public.wallet_transactions(
    user_id, wallet_type, transaction_type, amount, currency,
    description, reference_id, idempotency_key
  )
  values (
    auth.uid(), 'hotel_reviews', 'task_reward', v_amount, v_currency,
    'Hotel review writing reward', v_submission.id,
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

revoke all on function public.claim_hotel_review_reward(uuid) from public, anon;
grant execute on function public.claim_hotel_review_reward(uuid) to authenticated;
