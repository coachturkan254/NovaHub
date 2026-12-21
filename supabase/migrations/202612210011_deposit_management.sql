-- Nova Hub deposits: member-submitted M-Pesa Till payments with manual admin verification.
create table if not exists public.deposit_requests (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 amount numeric(12,2) not null check(amount>0),
 currency text not null default 'KES',
 payment_reference text not null,
 status text not null default 'pending_verification' check(status in ('pending_verification','verified','rejected')),
 admin_note text,
 requested_at timestamptz not null default now(),
 reviewed_at timestamptz,
 reviewed_by uuid references auth.users(id)
);
create unique index if not exists deposit_requests_payment_reference_uidx
 on public.deposit_requests(upper(payment_reference));
create index if not exists deposit_requests_user_created_idx
 on public.deposit_requests(user_id,requested_at desc);
create index if not exists deposit_requests_status_created_idx
 on public.deposit_requests(status,requested_at desc);

alter table public.deposit_requests enable row level security;
drop policy if exists "Members read own deposit requests" on public.deposit_requests;
create policy "Members read own deposit requests" on public.deposit_requests
 for select to authenticated using(user_id=auth.uid());
drop policy if exists "Admins read all deposit requests" on public.deposit_requests;
create policy "Admins read all deposit requests" on public.deposit_requests
 for select to authenticated using(exists(select 1 from public.admin_users a where a.user_id=auth.uid()));
revoke all on public.deposit_requests from anon,authenticated;
grant select on public.deposit_requests to authenticated;

create or replace function public.submit_deposit_request(p_amount numeric,p_payment_reference text)
returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
 v_user uuid:=auth.uid();
 v_country text;
 v_currency text;
 v_ref text:=upper(regexp_replace(trim(coalesce(p_payment_reference,'')),'[[:space:]]','','g'));
 v_id uuid;
begin
 if v_user is null then raise exception 'Please sign in again.'; end if;
 if p_amount is null or p_amount<=0 or p_amount>1000000 then raise exception 'Enter a deposit amount greater than zero and not above KES 1,000,000.'; end if;
 if length(v_ref)<8 or length(v_ref)>24 then raise exception 'Enter a valid M-Pesa transaction code.'; end if;
 select p.country,upper(coalesce(p.currency,'KES')) into v_country,v_currency
 from public.profiles p where p.id=v_user and p.account_status='active';
 if not found then raise exception 'Your Nova Hub account must be active to submit a deposit.'; end if;
 if lower(coalesce(v_country,''))<>'kenya' or v_currency<>'KES' then
  raise exception 'M-Pesa Till deposits are currently available only for Kenya accounts using KES.';
 end if;
 insert into public.deposit_requests(user_id,amount,currency,payment_reference)
 values(v_user,round(p_amount,2),'KES',v_ref) returning id into v_id;
 return v_id;
exception when unique_violation then
 raise exception 'This M-Pesa transaction code has already been submitted.';
end;
$$;

create or replace function public.admin_review_deposit(p_deposit_id uuid,p_approve boolean,p_admin_note text default null)
returns void
language plpgsql
security definer
set search_path=''
as $$
declare
 v_deposit public.deposit_requests%rowtype;
begin
 if auth.uid() is null or not exists(select 1 from public.admin_users a where a.user_id=auth.uid()) then
  raise exception 'Administrator access required.';
 end if;
 select * into v_deposit from public.deposit_requests where id=p_deposit_id for update;
 if not found then raise exception 'Deposit request not found.'; end if;
 if v_deposit.status<>'pending_verification' then raise exception 'This deposit has already been reviewed.'; end if;

 if p_approve then
  insert into public.wallet_transactions(user_id,wallet_type,transaction_type,amount,currency,description,idempotency_key)
  values(v_deposit.user_id,'affiliate','deposit_credit',v_deposit.amount,v_deposit.currency,
   'Verified M-Pesa deposit — '||v_deposit.payment_reference,'deposit_credit:'||v_deposit.id::text)
  on conflict(idempotency_key) do nothing;
  if not found then raise exception 'This deposit has already been credited.'; end if;

  insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
  values(v_deposit.user_id,'affiliate',v_deposit.amount,v_deposit.currency)
  on conflict on constraint wallet_accounts_user_id_wallet_type_key
  do update set balance=public.wallet_accounts.balance+excluded.balance,currency=excluded.currency,updated_at=now();
 end if;

 update public.deposit_requests set
  status=case when p_approve then 'verified' else 'rejected' end,
  admin_note=nullif(trim(coalesce(p_admin_note,'')),''),
  reviewed_at=now(),reviewed_by=auth.uid()
 where id=p_deposit_id;
end;
$$;

revoke all on function public.submit_deposit_request(numeric,text) from public,anon;
revoke all on function public.admin_review_deposit(uuid,boolean,text) from public,anon;
grant execute on function public.submit_deposit_request(numeric,text) to authenticated;
grant execute on function public.admin_review_deposit(uuid,boolean,text) to authenticated;
