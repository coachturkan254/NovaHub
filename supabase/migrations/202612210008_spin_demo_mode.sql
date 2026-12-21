-- Nova Hub Spin & Win: server-side DEMO rounds only.
-- This migration does not deduct from or credit any member wallet.
create table if not exists public.spin_demo_rounds (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  stake_amount numeric(12,2) not null check (stake_amount >= 50 and stake_amount <= 250 and mod(stake_amount - 50, 10) = 0),
  prize_amount numeric(12,2) not null check (prize_amount >= 0 and prize_amount <= stake_amount),
  currency text not null,
  created_at timestamptz not null default now()
);

create index if not exists spin_demo_rounds_user_created_idx
  on public.spin_demo_rounds(user_id, created_at desc);

alter table public.spin_demo_rounds enable row level security;

drop policy if exists "Members read own spin demo rounds" on public.spin_demo_rounds;
create policy "Members read own spin demo rounds"
  on public.spin_demo_rounds for select
  to authenticated
  using (user_id = auth.uid());

revoke insert, update, delete on public.spin_demo_rounds from anon, authenticated;
grant select on public.spin_demo_rounds to authenticated;

create or replace function public.spin_demo_play(p_stake numeric)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_currency text;
  v_status text;
  v_prize numeric(12,2);
  v_round_id uuid;
begin
  if v_user is null then
    raise exception 'Please sign in before trying the wheel.';
  end if;

  if p_stake is null or p_stake < 50 or p_stake > 250
     or mod(p_stake - 50, 10) <> 0 then
    raise exception 'Stake must be between 50 and 250, in steps of 10.';
  end if;

  select upper(coalesce(p.currency, 'KES')), p.account_status
    into v_currency, v_status
  from public.profiles p
  where p.id = v_user;

  if not found or v_status <> 'active' then
    raise exception 'Your account must be active to use Spin & Win.';
  end if;

  -- Weighted demonstration outcome: zero and smaller returns are favoured.
  -- Every possible prize is in 5-unit steps and cannot exceed the stake.
  select prize
    into v_prize
  from (
    select (n * 5)::numeric as prize,
           case
             when n = 0 then 100::numeric
             when n * 5 <= 50 then 3::numeric
             when n * 5 <= 80 then 2::numeric
             else 0.5::numeric
           end as weight
    from generate_series(0, floor(p_stake / 5)::integer) as g(n)
  ) weighted_prizes
  order by -ln(greatest(random(), 0.000000000001)) / weight
  limit 1;

  insert into public.spin_demo_rounds(user_id, stake_amount, prize_amount, currency)
  values (v_user, p_stake, v_prize, v_currency)
  returning id into v_round_id;

  return jsonb_build_object(
    'round_id', v_round_id,
    'stake', p_stake,
    'prize', v_prize,
    'currency', v_currency,
    'mode', 'demo'
  );
end;
$$;

revoke all on function public.spin_demo_play(numeric) from public;
grant execute on function public.spin_demo_play(numeric) to authenticated;
