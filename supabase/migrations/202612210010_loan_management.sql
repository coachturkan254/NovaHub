-- Nova Hub Loans: package applications, manual Till payment verification, manual disbursement and repayment tracking.
-- Run as a NEW QUERY in Supabase SQL Editor after this migration is committed.
-- First version is manual M-Pesa verification only; automatic confirmation can be connected later.

create table if not exists public.loan_packages (
  id uuid primary key default gen_random_uuid(),
  package_order integer not null unique,
  principal numeric(12,2) not null check (principal > 0),
  interest_rate numeric(5,2) not null check (interest_rate between 0 and 10),
  interest_amount numeric(12,2) not null check (interest_amount >= 0),
  processing_fee numeric(12,2) not null check (processing_fee > 0),
  currency text not null default 'KES',
  repayment_days integer not null default 60 check (repayment_days = 60),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into public.loan_packages(package_order,principal,interest_rate,interest_amount,processing_fee,currency,repayment_days,is_active)
values
 (1,1000,10,100,250,'KES',60,true),
 (2,3000,8,240,350,'KES',60,true),
 (3,5000,9,450,450,'KES',60,true),
 (4,8000,9,720,600,'KES',60,true),
 (5,10000,8,800,750,'KES',60,true),
 (6,12500,9,1125,900,'KES',60,true),
 (7,15000,10,1500,1100,'KES',60,true),
 (8,20000,9,1800,1300,'KES',60,true),
 (9,22500,10,2250,1500,'KES',60,true),
 (10,25000,10,2500,1750,'KES',60,true)
on conflict(package_order) do update set
 principal=excluded.principal,interest_rate=excluded.interest_rate,
 interest_amount=excluded.interest_amount,processing_fee=excluded.processing_fee,
 currency=excluded.currency,repayment_days=excluded.repayment_days,
 is_active=excluded.is_active,updated_at=now();

create table if not exists public.loan_applications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  package_id uuid not null references public.loan_packages(id),
  principal numeric(12,2) not null,
  interest_rate numeric(5,2) not null,
  interest_amount numeric(12,2) not null,
  processing_fee numeric(12,2) not null,
  total_repayment numeric(12,2) not null,
  currency text not null default 'KES',
  repayment_days integer not null default 60,
  payment_reference text not null,
  disbursement_reference text,
  fee_status text not null default 'pending_verification' check (fee_status in ('pending_verification','verified','rejected')),
  status text not null default 'pending_fee_verification' check (status in ('pending_fee_verification','pending_review','approved','rejected','disbursed','completed')),
  admin_note text,
  requested_at timestamptz not null default now(),
  fee_verified_at timestamptz,
  approved_at timestamptz,
  disbursed_at timestamptz,
  due_at timestamptz,
  repaid_amount numeric(12,2) not null default 0 check (repaid_amount >= 0),
  updated_at timestamptz not null default now(),
  constraint loan_repayment_math check (total_repayment = principal + interest_amount)
);

create unique index if not exists loan_applications_payment_reference_uidx
  on public.loan_applications(upper(payment_reference));
create unique index if not exists loan_applications_disbursement_reference_uidx on public.loan_applications(upper(disbursement_reference)) where disbursement_reference is not null;
create index if not exists loan_applications_user_created_idx
  on public.loan_applications(user_id,requested_at desc);
create index if not exists loan_applications_status_created_idx
  on public.loan_applications(status,requested_at desc);

create table if not exists public.loan_repayments (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.loan_applications(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  amount numeric(12,2) not null check (amount > 0),
  currency text not null,
  payment_reference text not null,
  admin_note text,
  recorded_by uuid not null references auth.users(id),
  recorded_at timestamptz not null default now()
);
create unique index if not exists loan_repayments_reference_uidx
  on public.loan_repayments(upper(payment_reference));
create index if not exists loan_repayments_application_idx
  on public.loan_repayments(application_id,recorded_at);

alter table public.loan_packages enable row level security;
alter table public.loan_applications enable row level security;
alter table public.loan_repayments enable row level security;

drop policy if exists "Members read active loan packages" on public.loan_packages;
create policy "Members read active loan packages" on public.loan_packages
 for select to authenticated using (is_active=true);
drop policy if exists "Admins manage loan packages" on public.loan_packages;
create policy "Admins manage loan packages" on public.loan_packages
 for all to authenticated
 using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()))
 with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

drop policy if exists "Members read own loan applications" on public.loan_applications;
create policy "Members read own loan applications" on public.loan_applications
 for select to authenticated using (user_id=auth.uid());
drop policy if exists "Admins read all loan applications" on public.loan_applications;
create policy "Admins read all loan applications" on public.loan_applications
 for select to authenticated using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

drop policy if exists "Members read own loan repayments" on public.loan_repayments;
create policy "Members read own loan repayments" on public.loan_repayments
 for select to authenticated using (user_id=auth.uid());
drop policy if exists "Admins manage loan repayments" on public.loan_repayments;
create policy "Admins manage loan repayments" on public.loan_repayments
 for all to authenticated
 using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()))
 with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

revoke all on public.loan_applications,public.loan_repayments from anon,authenticated;
grant select on public.loan_applications,public.loan_repayments to authenticated;
grant select on public.loan_packages to authenticated;

create or replace function public.submit_loan_application(p_package_id uuid,p_payment_reference text)
returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
 v_user uuid:=auth.uid();
 v_package public.loan_packages%rowtype;
 v_country text;
 v_currency text;
 v_id uuid;
 v_reference text:=upper(regexp_replace(trim(coalesce(p_payment_reference,'')),'[[:space:]]','','g'));
begin
 if v_user is null then raise exception 'Please sign in again.'; end if;
 if length(v_reference)<8 or length(v_reference)>24 then raise exception 'Enter a valid M-Pesa transaction code.'; end if;
 select p.country,upper(coalesce(p.currency,'KES')) into v_country,v_currency
 from public.profiles p where p.id=v_user and p.account_status='active';
 if not found then raise exception 'Your Nova Hub account must be active to apply for a loan.'; end if;
 if lower(coalesce(v_country,''))<>'kenya' or v_currency<>'KES' then
   raise exception 'Loan packages are currently available only to Kenya accounts using KES.';
 end if;
 select * into v_package from public.loan_packages where id=p_package_id and is_active=true;
 if not found then raise exception 'This loan package is no longer available.'; end if;
 if exists(select 1 from public.loan_applications a where a.user_id=v_user and a.status in ('pending_fee_verification','pending_review','approved','disbursed')) then
   raise exception 'You already have a loan application or an outstanding loan in progress.';
 end if;
 insert into public.loan_applications(user_id,package_id,principal,interest_rate,interest_amount,processing_fee,total_repayment,currency,repayment_days,payment_reference)
 values(v_user,v_package.id,v_package.principal,v_package.interest_rate,v_package.interest_amount,v_package.processing_fee,v_package.principal+v_package.interest_amount,v_package.currency,v_package.repayment_days,v_reference)
 returning id into v_id;
 return v_id;
exception when unique_violation then
 raise exception 'This M-Pesa transaction code has already been submitted.';
end;
$$;

create or replace function public.admin_verify_loan_fee(p_application_id uuid,p_verified boolean,p_admin_note text default null)
returns void
language plpgsql
security definer
set search_path=''
as $$
declare v_app public.loan_applications%rowtype;
begin
 if auth.uid() is null or not exists(select 1 from public.admin_users a where a.user_id=auth.uid()) then raise exception 'Administrator access required.'; end if;
 select * into v_app from public.loan_applications where id=p_application_id for update;
 if not found then raise exception 'Loan application not found.'; end if;
 if v_app.fee_status<>'pending_verification' then raise exception 'This processing fee has already been reviewed.'; end if;
 update public.loan_applications set
  fee_status=case when p_verified then 'verified' else 'rejected' end,
  status=case when p_verified then 'pending_review' else 'rejected' end,
  fee_verified_at=now(),admin_note=nullif(trim(coalesce(p_admin_note,'')),''),updated_at=now()
 where id=p_application_id;
end;
$$;

create or replace function public.admin_decide_loan_application(p_application_id uuid,p_approve boolean,p_admin_note text default null)
returns void
language plpgsql
security definer
set search_path=''
as $$
declare v_app public.loan_applications%rowtype;
begin
 if auth.uid() is null or not exists(select 1 from public.admin_users a where a.user_id=auth.uid()) then raise exception 'Administrator access required.'; end if;
 select * into v_app from public.loan_applications where id=p_application_id for update;
 if not found then raise exception 'Loan application not found.'; end if;
 if v_app.fee_status<>'verified' or v_app.status<>'pending_review' then raise exception 'Only applications with verified fees can be approved or rejected.'; end if;
 update public.loan_applications set status=case when p_approve then 'approved' else 'rejected' end,
  approved_at=case when p_approve then now() else null end,
  admin_note=nullif(trim(coalesce(p_admin_note,'')),''),updated_at=now()
 where id=p_application_id;
end;
$$;

create or replace function public.admin_record_loan_disbursement(p_application_id uuid,p_payment_reference text,p_admin_note text default null)
returns void
language plpgsql
security definer
set search_path=''
as $$
declare v_app public.loan_applications%rowtype; v_ref text:=upper(regexp_replace(trim(coalesce(p_payment_reference,'')),'[[:space:]]','','g'));
begin
 if auth.uid() is null or not exists(select 1 from public.admin_users a where a.user_id=auth.uid()) then raise exception 'Administrator access required.'; end if;
 if length(v_ref)<8 or length(v_ref)>24 then raise exception 'Enter the M-Pesa transaction code for the loan disbursement.'; end if;
 select * into v_app from public.loan_applications where id=p_application_id for update;
 if not found then raise exception 'Loan application not found.'; end if;
 if v_app.status<>'approved' then raise exception 'Only an approved loan can be marked as disbursed.'; end if;
 update public.loan_applications set status='disbursed',disbursed_at=now(),due_at=now()+make_interval(days=>repayment_days),disbursement_reference=v_ref,
  admin_note=coalesce(nullif(trim(coalesce(p_admin_note,'')),''),admin_note),updated_at=now()
 where id=p_application_id;
end;
$$;

create or replace function public.admin_record_loan_repayment(p_application_id uuid,p_amount numeric,p_payment_reference text,p_admin_note text default null)
returns numeric
language plpgsql
security definer
set search_path=''
as $$
declare v_app public.loan_applications%rowtype; v_ref text:=upper(regexp_replace(trim(coalesce(p_payment_reference,'')),'[[:space:]]','','g')); v_outstanding numeric(12,2);
begin
 if auth.uid() is null or not exists(select 1 from public.admin_users a where a.user_id=auth.uid()) then raise exception 'Administrator access required.'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'Enter a repayment amount greater than zero.'; end if;
 if length(v_ref)<8 or length(v_ref)>24 then raise exception 'Enter a valid repayment transaction reference.'; end if;
 select * into v_app from public.loan_applications where id=p_application_id for update;
 if not found then raise exception 'Loan application not found.'; end if;
 if v_app.status not in ('disbursed','completed') then raise exception 'Repayments can only be recorded for a disbursed loan.'; end if;
 v_outstanding:=v_app.total_repayment-v_app.repaid_amount;
 if p_amount>v_outstanding then raise exception 'Repayment is greater than the outstanding balance ('||v_outstanding||').'; end if;
 insert into public.loan_repayments(application_id,user_id,amount,currency,payment_reference,admin_note,recorded_by)
 values(p_application_id,v_app.user_id,p_amount,v_app.currency,v_ref,nullif(trim(coalesce(p_admin_note,'')),''),auth.uid());
 update public.loan_applications set repaid_amount=repaid_amount+p_amount,
  status=case when repaid_amount+p_amount>=total_repayment then 'completed' else 'disbursed' end,updated_at=now()
 where id=p_application_id returning total_repayment-repaid_amount into v_outstanding;
 return v_outstanding;
exception when unique_violation then
 raise exception 'This repayment transaction reference has already been recorded.';
end;
$$;

revoke all on function public.submit_loan_application(uuid,text) from public,anon;
revoke all on function public.admin_verify_loan_fee(uuid,boolean,text) from public,anon;
revoke all on function public.admin_decide_loan_application(uuid,boolean,text) from public,anon;
revoke all on function public.admin_record_loan_disbursement(uuid,text,text) from public,anon;
revoke all on function public.admin_record_loan_repayment(uuid,numeric,text,text) from public,anon;
grant execute on function public.submit_loan_application(uuid,text) to authenticated;
grant execute on function public.admin_verify_loan_fee(uuid,boolean,text) to authenticated;
grant execute on function public.admin_decide_loan_application(uuid,boolean,text) to authenticated;
grant execute on function public.admin_record_loan_disbursement(uuid,text,text) to authenticated;
grant execute on function public.admin_record_loan_repayment(uuid,numeric,text,text) to authenticated;
