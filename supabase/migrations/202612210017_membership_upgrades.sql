-- Nova Hub membership upgrades with manual M-Pesa verification.
alter table public.profiles add column if not exists membership_tier text not null default 'standard'
 check (membership_tier in ('standard','silver','gold','platinum'));

create table if not exists public.membership_upgrade_requests (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 tier text not null check (tier in ('silver','gold','platinum')),
 base_amount_kes numeric(12,2) not null check (base_amount_kes in (500,750,1000)),
 quoted_amount numeric(14,2) not null check (quoted_amount>0),
 currency text not null,
 exchange_rate numeric(18,8) not null check (exchange_rate>0),
 payment_reference text not null,
 status text not null default 'pending_verification' check(status in ('pending_verification','verified','rejected')),
 admin_note text,
 requested_at timestamptz not null default now(),
 reviewed_at timestamptz,
 reviewed_by uuid references auth.users(id)
);
create unique index if not exists membership_upgrade_payment_reference_uidx
 on public.membership_upgrade_requests(upper(payment_reference));
create index if not exists membership_upgrade_user_idx
 on public.membership_upgrade_requests(user_id,requested_at desc);
create index if not exists membership_upgrade_status_idx
 on public.membership_upgrade_requests(status,requested_at desc);

alter table public.membership_upgrade_requests enable row level security;
drop policy if exists "Members read own membership upgrades" on public.membership_upgrade_requests;
create policy "Members read own membership upgrades" on public.membership_upgrade_requests
 for select to authenticated using(user_id=auth.uid());
drop policy if exists "Admins read membership upgrades" on public.membership_upgrade_requests;
create policy "Admins read membership upgrades" on public.membership_upgrade_requests
 for select to authenticated using(exists(select 1 from public.admin_users a where a.user_id=auth.uid()));
revoke all on public.membership_upgrade_requests from anon,authenticated;
grant select on public.membership_upgrade_requests to authenticated;

create or replace function public.submit_membership_upgrade(
 p_tier text,p_quoted_amount numeric,p_currency text,p_exchange_rate numeric,p_payment_reference text
) returns uuid language plpgsql security definer set search_path='' as $$
declare
 v_user uuid:=auth.uid(); v_profile_currency text; v_base numeric; v_tier text:=lower(trim(coalesce(p_tier,'')));
 v_currency text:=upper(trim(coalesce(p_currency,'')));
 v_ref text:=upper(regexp_replace(trim(coalesce(p_payment_reference,'')),'[[:space:]]','','g'));
 v_id uuid;
begin
 if v_user is null then raise exception 'Please sign in again.'; end if;
 select upper(coalesce(currency,'KES')) into v_profile_currency from public.profiles
 where id=v_user and account_status='active';
 if not found then raise exception 'Your Nova Hub account must be active to upgrade.'; end if;
 if v_tier not in ('silver','gold','platinum') then raise exception 'Choose a valid membership package.'; end if;
 v_base:=case v_tier when 'silver' then 500 when 'gold' then 750 else 1000 end;
 if v_currency<>v_profile_currency then raise exception 'The payment currency must match your registered account currency.'; end if;
 if v_currency<>'KES' then raise exception 'This M-Pesa Till currently accepts KES payments only. Please contact support for a local payment method.'; end if;
 if p_quoted_amount is null or p_quoted_amount<=0 or p_exchange_rate is null or p_exchange_rate<=0 then raise exception 'The converted package price is invalid. Refresh and try again.'; end if;
 if abs(p_quoted_amount-(v_base*p_exchange_rate))>greatest(0.02,v_base*p_exchange_rate*0.002) then raise exception 'The converted package price does not match the submitted exchange-rate quote. Refresh and try again.'; end if;
 if length(v_ref)<8 or length(v_ref)>24 then raise exception 'Enter a valid M-Pesa transaction code.'; end if;
 if exists(select 1 from public.membership_upgrade_requests where user_id=v_user and status='pending_verification') then raise exception 'You already have an upgrade payment awaiting verification.'; end if;
 if (case when v_tier='silver' then 1 when v_tier='gold' then 2 else 3 end) <=
    (case (select membership_tier from public.profiles where id=v_user) when 'silver' then 1 when 'gold' then 2 when 'platinum' then 3 else 0 end)
 then raise exception 'You already have this package or a higher membership tier.'; end if;
 insert into public.membership_upgrade_requests(user_id,tier,base_amount_kes,quoted_amount,currency,exchange_rate,payment_reference)
 values(v_user,v_tier,v_base,round(p_quoted_amount,2),v_currency,p_exchange_rate,v_ref) returning id into v_id;
 return v_id;
exception when unique_violation then raise exception 'This M-Pesa transaction code has already been submitted.';
end $$;

create or replace function public.admin_review_membership_upgrade(p_request_id uuid,p_approve boolean,p_admin_note text default null)
returns void language plpgsql security definer set search_path='' as $$
declare v_req public.membership_upgrade_requests%rowtype;
begin
 if auth.uid() is null or not exists(select 1 from public.admin_users a where a.user_id=auth.uid()) then raise exception 'Administrator access required.'; end if;
 select * into v_req from public.membership_upgrade_requests where id=p_request_id for update;
 if not found then raise exception 'Membership upgrade request not found.'; end if;
 if v_req.status<>'pending_verification' then raise exception 'This upgrade request has already been reviewed.'; end if;
 if p_approve then
  update public.profiles set membership_tier=v_req.tier where id=v_req.user_id;
 end if;
 update public.membership_upgrade_requests set status=case when p_approve then 'verified' else 'rejected' end,
 admin_note=nullif(trim(coalesce(p_admin_note,'')),''),
 reviewed_at=now(),reviewed_by=auth.uid() where id=p_request_id;
end $$;

revoke all on function public.submit_membership_upgrade(text,numeric,text,numeric,text) from public,anon;
revoke all on function public.admin_review_membership_upgrade(uuid,boolean,text) from public,anon;
grant execute on function public.submit_membership_upgrade(text,numeric,text,numeric,text) to authenticated;
grant execute on function public.admin_review_membership_upgrade(uuid,boolean,text) to authenticated;
