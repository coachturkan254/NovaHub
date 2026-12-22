-- Country-specific withdrawal minimums for NovaHub.
-- Existing Kenya limits are preserved exactly. Other countries start disabled
-- with blank (zero) minimums until an administrator configures them.

create table if not exists public.withdrawal_country_rules (
  id uuid primary key default gen_random_uuid(),
  country text not null,
  currency text not null,
  wallet_option text not null check (wallet_option in (
    'affiliate','chatting','teaching','youtube','surveys','tiktok','other_tasks'
  )),
  minimum_amount numeric(18,2) not null default 0 check (minimum_amount >= 0),
  is_enabled boolean not null default false,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  constraint withdrawal_country_rules_country_wallet_unique unique (country,wallet_option)
);

alter table public.withdrawal_country_rules enable row level security;

insert into public.withdrawal_country_rules
  (country,currency,wallet_option,minimum_amount,is_enabled)
select c.country,c.currency,w.wallet_option,
  case when c.country='Kenya' and w.wallet_option='affiliate' then 150
       when c.country='Kenya' then 1000 else 0 end,
  (c.country='Kenya')
from (values
  ('Kenya','KES'),
  ('Uganda','UGX'),
  ('Ghana','GHS'),
  ('Cameroon','XAF'),
  ('Tanzania','TZS'),
  ('Rwanda','RWF'),
  ('Malawi','MWK')
) as c(country,currency)
cross join (values
  ('affiliate'),('chatting'),('teaching'),('surveys'),
  ('tiktok'),('youtube'),('other_tasks')
) as w(wallet_option)
on conflict (country,wallet_option) do nothing;

create or replace function public.get_admin_withdrawal_country_rules()
returns table (
  country text,
  currency text,
  wallet_option text,
  minimum_amount numeric,
  is_enabled boolean,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if not public.is_novahub_admin() then
    raise exception 'Administrator access required';
  end if;

  return query
  select r.country,r.currency,r.wallet_option,r.minimum_amount,r.is_enabled,r.updated_at
  from public.withdrawal_country_rules r
  order by r.country,
    array_position(array['affiliate','chatting','teaching','surveys','tiktok','youtube','other_tasks'],r.wallet_option);
end;
$function$;

create or replace function public.admin_add_withdrawal_country(
  p_country text,
  p_currency text
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_country text := nullif(trim(p_country),'');
  v_currency text := upper(nullif(trim(p_currency),''));
begin
  if not public.is_novahub_admin() then
    raise exception 'Administrator access required';
  end if;
  if v_country is null or length(v_country)>80 then
    raise exception 'Enter a valid country name';
  end if;
  if v_currency is null or v_currency !~ '^[A-Z]{3,5}$' then
    raise exception 'Enter a valid currency code';
  end if;

  insert into public.withdrawal_country_rules
    (country,currency,wallet_option,minimum_amount,is_enabled)
  select v_country,v_currency,w.wallet_option,0,false
  from (values
    ('affiliate'),('chatting'),('teaching'),('surveys'),
    ('tiktok'),('youtube'),('other_tasks')
  ) as w(wallet_option)
  on conflict (country,wallet_option) do update
    set currency=excluded.currency,updated_at=now(),updated_by=auth.uid();
end;
$function$;

create or replace function public.admin_save_withdrawal_country_rule(
  p_country text,
  p_currency text,
  p_wallet_option text,
  p_minimum_amount numeric,
  p_is_enabled boolean
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_country text := nullif(trim(p_country),'');
  v_currency text := upper(nullif(trim(p_currency),''));
begin
  if not public.is_novahub_admin() then
    raise exception 'Administrator access required';
  end if;
  if v_country is null or v_currency is null or v_currency !~ '^[A-Z]{3,5}$' then
    raise exception 'Country and currency are required';
  end if;
  if p_wallet_option not in ('affiliate','chatting','teaching','youtube','surveys','tiktok','other_tasks') then
    raise exception 'Invalid withdrawal option';
  end if;
  if p_minimum_amount is null or p_minimum_amount < 0 then
    raise exception 'Minimum amount must be zero or greater';
  end if;

  insert into public.withdrawal_country_rules
    (country,currency,wallet_option,minimum_amount,is_enabled,updated_at,updated_by)
  values
    (v_country,v_currency,p_wallet_option,p_minimum_amount,coalesce(p_is_enabled,false),now(),auth.uid())
  on conflict (country,wallet_option) do update
    set currency=excluded.currency,
        minimum_amount=excluded.minimum_amount,
        is_enabled=excluded.is_enabled,
        updated_at=now(),
        updated_by=auth.uid();
end;
$function$;

create or replace function public.request_wallet_withdrawal(
  p_wallet_option text,
  p_amount numeric,
  p_request_key text
)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_phone text;
  v_country text;
  v_currency text;
  v_minimum numeric(18,2);
  v_rule_enabled boolean;
  v_request_id uuid;
  v_existing_id uuid;
  v_available numeric(18,2);
  v_remaining numeric(18,2);
  v_take numeric(18,2);
  v_wallet record;
  v_wallet_types text[];
begin
  if v_user_id is null then
    raise exception 'Please sign in first';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Enter a valid withdrawal amount';
  end if;
  if p_request_key is null or length(trim(p_request_key)) = 0 then
    raise exception 'A request key is required';
  end if;
  if p_wallet_option not in (
    'affiliate','chatting','teaching','youtube','surveys','tiktok','other_tasks'
  ) then
    raise exception 'Invalid withdrawal option';
  end if;

  select nullif(trim(phone),''),nullif(trim(country),'')
  into v_phone,v_country
  from public.profiles
  where id=v_user_id;

  if v_phone is null then
    raise exception 'Please add a valid phone number to your profile';
  end if;
  if v_country is null then
    raise exception 'Please set your country in your profile before requesting a withdrawal';
  end if;

  if p_wallet_option='other_tasks' then
    v_wallet_types := array['hotel_reviews','ai_training','writing_blogging','app_reviews','games'];
  else
    v_wallet_types := array[p_wallet_option];
  end if;

  perform 1
  from public.wallet_accounts
  where user_id=v_user_id and wallet_type=any(v_wallet_types)
  order by wallet_type
  for update;

  select min(currency),sum(balance)
  into v_currency,v_available
  from public.wallet_accounts
  where user_id=v_user_id and wallet_type=any(v_wallet_types);

  if v_currency is null or v_available is null then
    raise exception 'Wallet accounts not found';
  end if;

  if exists (
    select 1 from public.wallet_accounts
    where user_id=v_user_id
      and wallet_type=any(v_wallet_types)
      and currency<>v_currency
  ) then
    raise exception 'Wallet currencies do not match';
  end if;

  select minimum_amount,is_enabled
  into v_minimum,v_rule_enabled
  from public.withdrawal_country_rules
  where country=v_country
    and currency=v_currency
    and wallet_option=p_wallet_option;

  if not found then
    raise exception 'Withdrawals are not configured for % (%). Please contact support.',v_country,v_currency;
  end if;
  if not coalesce(v_rule_enabled,false) then
    raise exception 'Withdrawals are currently disabled for % in %.',p_wallet_option,v_country;
  end if;
  if p_amount<v_minimum then
    raise exception 'Minimum withdrawal is % %',v_minimum,v_currency;
  end if;
  if p_amount>v_available then
    raise exception 'Insufficient wallet balance';
  end if;

  insert into public.withdrawal_requests (
    user_id,wallet_option,amount,currency,payment_phone,request_key
  )
  values (
    v_user_id,p_wallet_option,p_amount,v_currency,v_phone,p_request_key
  )
  on conflict (user_id,request_key) do nothing
  returning id into v_request_id;

  if v_request_id is null then
    select id into v_existing_id
    from public.withdrawal_requests
    where user_id=v_user_id and request_key=p_request_key;
    return v_existing_id;
  end if;

  v_remaining:=p_amount;
  for v_wallet in
    select wallet_type,balance
    from public.wallet_accounts
    where user_id=v_user_id
      and wallet_type=any(v_wallet_types)
      and balance>0
    order by array_position(v_wallet_types,wallet_type)
    for update
  loop
    exit when v_remaining<=0;
    v_take:=least(v_wallet.balance,v_remaining);

    update public.wallet_accounts
    set balance=balance-v_take,updated_at=now()
    where user_id=v_user_id and wallet_type=v_wallet.wallet_type;

    insert into public.wallet_transactions (
      user_id,wallet_type,transaction_type,amount,currency,description,idempotency_key
    )
    values (
      v_user_id,v_wallet.wallet_type,'withdrawal',v_take,v_currency,
      'Withdrawal request '||v_request_id::text,
      v_request_id::text||':'||v_wallet.wallet_type
    );

    v_remaining:=v_remaining-v_take;
  end loop;

  if v_remaining>0 then
    raise exception 'Insufficient wallet balance';
  end if;

  return v_request_id;
end;
$function$;

revoke all on function public.get_admin_withdrawal_country_rules() from public;
revoke all on function public.admin_add_withdrawal_country(text,text) from public;
revoke all on function public.admin_save_withdrawal_country_rule(text,text,text,numeric,boolean) from public;
grant execute on function public.get_admin_withdrawal_country_rules() to authenticated;
grant execute on function public.admin_add_withdrawal_country(text,text) to authenticated;
grant execute on function public.admin_save_withdrawal_country_rule(text,text,text,numeric,boolean) to authenticated;
grant execute on function public.request_wallet_withdrawal(text,numeric,text) to authenticated;
