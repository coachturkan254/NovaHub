-- NovaHub: connect member withdrawal display and affiliate payouts to the admin tables.
-- Apply as a NEW QUERY in Supabase SQL Editor.

-- Member-safe read: returns only the signed-in member's own country/currency rules.
create or replace function public.get_my_withdrawal_country_rules()
returns table (
  wallet_option text,
  currency text,
  minimum_amount numeric,
  is_enabled boolean
)
language sql
security definer
set search_path = ''
as $function$
  select r.wallet_option, upper(r.currency), r.minimum_amount, r.is_enabled
  from public.withdrawal_country_rules r
  join public.profiles p on lower(trim(p.country)) = lower(trim(r.country))
  where p.id = auth.uid()
    and exists (
      select 1 from public.wallet_accounts w
      where w.user_id = auth.uid()
        and upper(w.currency) = upper(r.currency)
    )
  order by r.wallet_option;
$function$;

revoke all on function public.get_my_withdrawal_country_rules() from public, anon;
grant execute on function public.get_my_withdrawal_country_rules() to authenticated;

-- Match the six arguments used by the current admin portal. Currency is read
-- from the selected sponsor-country table, so amounts remain in that currency.
drop function if exists public.admin_save_country_referral_commission(text,text,text,numeric,numeric,numeric,boolean);
drop function if exists public.admin_save_country_referral_commission(text,text,numeric,numeric,numeric,boolean);
create function public.admin_save_country_referral_commission(
  p_sponsor_country text,
  p_invited_country text,
  p_level1_amount numeric,
  p_level2_amount numeric,
  p_level3_amount numeric,
  p_is_enabled boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_currency text;
begin
  if not public.is_novahub_admin() then
    raise exception 'Administrator access required';
  end if;
  if nullif(trim(p_sponsor_country),'') is null
     or nullif(trim(p_invited_country),'') is null then
    raise exception 'Sponsor country and invited country are required';
  end if;
  if p_level1_amount is null or p_level1_amount < 0
     or p_level2_amount is null or p_level2_amount < 0
     or p_level3_amount is null or p_level3_amount < 0 then
    raise exception 'Commission amounts must be zero or greater';
  end if;

  select upper(r.sponsor_currency) into v_currency
  from public.country_referral_commissions r
  where lower(trim(r.sponsor_country)) = lower(trim(p_sponsor_country))
  limit 1;

  if v_currency is null then
    raise exception 'Create the sponsor country table and currency first.';
  end if;

  insert into public.country_referral_commissions (
    sponsor_country, sponsor_currency, invited_country,
    level1_amount, level2_amount, level3_amount, is_enabled,
    updated_at, updated_by
  )
  values (
    trim(p_sponsor_country), v_currency, trim(p_invited_country),
    p_level1_amount, p_level2_amount, p_level3_amount,
    coalesce(p_is_enabled,false), now(), auth.uid()
  )
  on conflict (sponsor_country, invited_country) do update
  set sponsor_currency = excluded.sponsor_currency,
      level1_amount = excluded.level1_amount,
      level2_amount = excluded.level2_amount,
      level3_amount = excluded.level3_amount,
      is_enabled = excluded.is_enabled,
      updated_at = now(),
      updated_by = auth.uid();
end;
$function$;

revoke all on function public.admin_save_country_referral_commission(text,text,numeric,numeric,numeric,boolean) from public, anon;
grant execute on function public.admin_save_country_referral_commission(text,text,numeric,numeric,numeric,boolean) to authenticated;

-- Replace the legacy activation lookup so commissions use the new sponsor-country
-- x invited-country matrix, and each upline earns in their own currency.
-- Fix referral commissions to use each sponsor's own country and currency.
-- Preserve activation checks, referral traversal, idempotency keys and response shape.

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

        v_reward_key := case v_level
            when 1 then 'affiliate_l1'
            when 2 then 'affiliate_l2'
            else 'affiliate_l3'
        end;

        -- Reward belongs to the sponsor, not the newly activated member.
        -- Commission is selected by the sponsor's country and the newly activated
        -- member's country. The amount is always denominated in the sponsor's currency.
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
        'reward_currency', upper(coalesce(v_profile.currency,''))
    );
end;
$function$;

