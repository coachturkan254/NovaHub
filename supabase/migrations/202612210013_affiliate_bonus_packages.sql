-- Nova Hub: one-time direct-active-affiliate bonus packages.
create table if not exists public.affiliate_bonus_claims (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 package_no integer not null check (package_no between 1 and 10),
 required_affiliates integer not null,
 bonus_amount numeric(12,2) not null check (bonus_amount > 0),
 currency text not null default 'KES',
 claimed_at timestamptz not null default now(),
 unique(user_id, package_no)
);
create index if not exists affiliate_bonus_claims_user_idx
 on public.affiliate_bonus_claims(user_id, claimed_at desc);
alter table public.affiliate_bonus_claims enable row level security;
drop policy if exists "Members read own affiliate bonus claims" on public.affiliate_bonus_claims;
create policy "Members read own affiliate bonus claims"
 on public.affiliate_bonus_claims for select to authenticated using (user_id = auth.uid());
revoke all on public.affiliate_bonus_claims from anon, authenticated;
grant select on public.affiliate_bonus_claims to authenticated;

create or replace function public.get_affiliate_bonus_status()
returns table (
 package_no integer,
 required_affiliates integer,
 bonus_amount numeric,
 active_affiliates bigint,
 is_claimed boolean,
 can_claim boolean,
 claimed_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
 with packages(package_no, required_affiliates, bonus_amount) as (
  values
   (1,30,100::numeric),(2,50,150::numeric),(3,70,200::numeric),
   (4,90,250::numeric),(5,120,300::numeric),(6,150,350::numeric),
   (7,180,400::numeric),(8,220,450::numeric),(9,260,500::numeric),(10,300,600::numeric)
 ),
 me as (
  select p.id, count(ref.id) filter (where ref.account_status = 'active') as active_count
  from public.profiles p
  left join public.profiles ref on ref.referred_by = p.id
  where p.id = auth.uid() and p.account_status = 'active'
  group by p.id
 )
 select x.package_no, x.required_affiliates, x.bonus_amount,
        coalesce(me.active_count,0)::bigint,
        (c.id is not null),
        (coalesce(me.active_count,0) >= x.required_affiliates and c.id is null),
        c.claimed_at
 from packages x
 cross join me
 left join public.affiliate_bonus_claims c
  on c.user_id = me.id and c.package_no = x.package_no
 order by x.package_no;
$$;

create or replace function public.claim_affiliate_bonus(p_package_no integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
 v_user uuid := auth.uid();
 v_required integer;
 v_amount numeric(12,2);
 v_count bigint;
 v_currency text;
 v_country text;
 v_claim_id uuid;
begin
 if v_user is null then raise exception 'Please sign in to claim your bonus.'; end if;
 if p_package_no is null or p_package_no < 1 or p_package_no > 10 then
  raise exception 'Invalid bonus package.';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(v_user::text || ':affiliate-bonus', 0));

 select p.country, upper(coalesce(p.currency,'KES'))
 into v_country, v_currency
 from public.profiles p
 where p.id = v_user and p.account_status = 'active'
 for update;
 if not found then raise exception 'Your account must be active to claim a bonus.'; end if;
 if lower(coalesce(v_country,'')) <> 'kenya' or v_currency <> 'KES' then
  raise exception 'These bonus packages currently pay in KES and are available to Kenya accounts.';
 end if;

 select required_affiliates, bonus_amount into v_required, v_amount
 from (values
  (1,30,100::numeric),(2,50,150::numeric),(3,70,200::numeric),
  (4,90,250::numeric),(5,120,300::numeric),(6,150,350::numeric),
  (7,180,400::numeric),(8,220,450::numeric),(9,260,500::numeric),(10,300,600::numeric)
 ) as p(package_no,required_affiliates,bonus_amount)
 where p.package_no = p_package_no;

 if exists(select 1 from public.affiliate_bonus_claims c where c.user_id=v_user and c.package_no=p_package_no) then
  raise exception 'You have already claimed this bonus package.';
 end if;

 select count(*) into v_count
 from public.profiles ref
 where ref.referred_by = v_user and ref.account_status = 'active';
 if v_count < v_required then
  raise exception 'You need % active Level 1 affiliates. Your current total is %.', v_required, v_count;
 end if;

 insert into public.affiliate_bonus_claims(user_id,package_no,required_affiliates,bonus_amount,currency)
 values(v_user,p_package_no,v_required,v_amount,'KES')
 returning id into v_claim_id;

 insert into public.wallet_transactions(
  user_id,wallet_type,transaction_type,amount,currency,description,idempotency_key
 ) values (
  v_user,'affiliate','affiliate_bonus',v_amount,'KES',
  'Affiliate milestone bonus — package '||p_package_no||' ('||v_required||' active Level 1 affiliates)',
  'affiliate_bonus:'||v_claim_id::text
 );

 insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
 values(v_user,'affiliate',v_amount,'KES')
 on conflict on constraint wallet_accounts_user_id_wallet_type_key
 do update set balance=public.wallet_accounts.balance+excluded.balance,
               currency=excluded.currency,updated_at=now();

 return jsonb_build_object(
  'success',true,'package_no',p_package_no,'bonus_amount',v_amount,
  'currency','KES','active_affiliates',v_count
 );
end;
$$;

revoke all on function public.get_affiliate_bonus_status() from public, anon;
revoke all on function public.claim_affiliate_bonus(integer) from public, anon;
grant execute on function public.get_affiliate_bonus_status() to authenticated;
grant execute on function public.claim_affiliate_bonus(integer) to authenticated;
