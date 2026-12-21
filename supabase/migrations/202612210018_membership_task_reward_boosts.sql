-- Nova Hub membership task-reward boosts
-- Applies only to future task_reward and practice_reward wallet transactions.
-- Referral rewards, deposits, withdrawals, loans and existing transactions are untouched.

alter table public.wallet_transactions
  add column if not exists membership_base_amount numeric(14,2),
  add column if not exists membership_bonus_percent smallint;

create or replace function public.apply_membership_task_reward_before_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tier text;
  v_percent smallint := 0;
begin
  if new.transaction_type not in ('task_reward','practice_reward') then
    new.membership_base_amount := null;
    new.membership_bonus_percent := null;
    return new;
  end if;

  select lower(coalesce(p.membership_tier,'standard'))
    into v_tier
  from public.profiles p
  where p.id = new.user_id;

  v_percent := case v_tier
    when 'silver' then 10
    when 'gold' then 20
    when 'platinum' then 30
    else 0
  end;

  new.membership_base_amount := round(new.amount,2);
  new.membership_bonus_percent := v_percent;

  if v_percent > 0 then
    new.amount := round(new.amount * (1 + v_percent::numeric / 100),2);
    new.description := coalesce(new.description,'Task reward')
      || ' (' || initcap(v_tier) || ' +' || v_percent::text || '%)';
  end if;

  return new;
end;
$$;

create or replace function public.apply_membership_task_reward_wallet_bonus()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_bonus numeric(14,2);
begin
  if new.membership_base_amount is null
     or coalesce(new.membership_bonus_percent,0) <= 0 then
    return new;
  end if;

  v_bonus := round(new.amount - new.membership_base_amount,2);
  if v_bonus <= 0 then
    return new;
  end if;

  -- Existing task RPCs add the base reward to the wallet immediately after
  -- inserting the transaction. Add only the membership difference here.
  insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
  values(new.user_id,new.wallet_type,v_bonus,new.currency)
  on conflict on constraint wallet_accounts_user_id_wallet_type_key
  do update set
    balance = public.wallet_accounts.balance + excluded.balance,
    currency = excluded.currency,
    updated_at = now();

  return new;
end;
$$;

drop trigger if exists wallet_transactions_membership_reward_before
  on public.wallet_transactions;
create trigger wallet_transactions_membership_reward_before
before insert on public.wallet_transactions
for each row
execute function public.apply_membership_task_reward_before_insert();

drop trigger if exists wallet_transactions_membership_reward_after
  on public.wallet_transactions;
create trigger wallet_transactions_membership_reward_after
after insert on public.wallet_transactions
for each row
execute function public.apply_membership_task_reward_wallet_bonus();

comment on column public.wallet_transactions.membership_base_amount is
  'Original task reward before membership percentage boost; null for non-task transactions.';
comment on column public.wallet_transactions.membership_bonus_percent is
  'Membership boost percentage applied to this task reward; null for non-task transactions.';
