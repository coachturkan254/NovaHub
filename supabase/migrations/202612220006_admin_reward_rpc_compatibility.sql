-- NovaHub: align admin portal RPC names with the country reward tables.
-- Adds the task reward RPC names used by admin.html and the missing invited-country action.

drop function if exists public.get_admin_country_task_reward_rules();

create function public.get_admin_country_task_reward_rules()
returns table (
  country text,
  currency text,
  task_key text,
  reward_amount numeric,
  is_enabled boolean,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not public.is_novahub_admin() then
    raise exception 'Administrator access required';
  end if;

  return query
  select r.country,r.currency,r.task_key,r.reward_amount,r.is_enabled,r.updated_at
  from public.country_task_reward_rules r
  order by r.country,
    array_position(array[
      'chatting','teaching','surveys','tiktok','youtube',
      'hotel_reviews','app_reviews','writing_blogging','ai_training'
    ],r.task_key);
end;
$function$;

drop function if exists public.admin_save_country_task_reward_rule(text,text,text,numeric,boolean);

create function public.admin_save_country_task_reward_rule(
  p_country text,
  p_currency text,
  p_task_key text,
  p_reward_amount numeric,
  p_is_enabled boolean
)
returns void
language plpgsql
security definer
set search_path = ''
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

  if p_task_key not in (
    'chatting','teaching','surveys','tiktok','youtube',
    'hotel_reviews','app_reviews','writing_blogging','ai_training'
  ) then
    raise exception 'Invalid task reward type';
  end if;

  if p_reward_amount is null or p_reward_amount < 0 then
    raise exception 'Reward must be zero or greater';
  end if;

  insert into public.country_task_reward_rules
    (country,currency,task_key,reward_amount,is_enabled,updated_at,updated_by)
  values
    (v_country,v_currency,p_task_key,p_reward_amount,coalesce(p_is_enabled,false),now(),auth.uid())
  on conflict (country,task_key) do update
    set currency=excluded.currency,
        reward_amount=excluded.reward_amount,
        is_enabled=excluded.is_enabled,
        updated_at=now(),
        updated_by=auth.uid();
end;
$function$;

create or replace function public.admin_add_referral_invited_country(
  p_sponsor_country text,
  p_invited_country text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_sponsor text := nullif(trim(p_sponsor_country),'');
  v_invited text := nullif(trim(p_invited_country),'');
  v_currency text;
begin
  if not public.is_novahub_admin() then
    raise exception 'Administrator access required';
  end if;

  if v_sponsor is null or v_invited is null then
    raise exception 'Sponsor country and invited country are required';
  end if;

  select upper(r.sponsor_currency)
    into v_currency
  from public.country_referral_commissions r
  where lower(trim(r.sponsor_country))=lower(v_sponsor)
  limit 1;

  if v_currency is null then
    raise exception 'Create the sponsor country table before adding invited countries.';
  end if;

  insert into public.country_referral_commissions
    (sponsor_country,sponsor_currency,invited_country,
     level1_amount,level2_amount,level3_amount,is_enabled,updated_at,updated_by)
  values
    (v_sponsor,v_currency,v_invited,0,0,0,false,now(),auth.uid())
  on conflict (sponsor_country,invited_country) do nothing;
end;
$function$;

revoke all on function public.get_admin_country_task_reward_rules() from public,anon;
revoke all on function public.admin_save_country_task_reward_rule(text,text,text,numeric,boolean) from public,anon;
revoke all on function public.admin_add_referral_invited_country(text,text) from public,anon;

grant execute on function public.get_admin_country_task_reward_rules() to authenticated;
grant execute on function public.admin_save_country_task_reward_rule(text,text,text,numeric,boolean) to authenticated;
grant execute on function public.admin_add_referral_invited_country(text,text) to authenticated;
