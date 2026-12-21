-- NovaHub Writing & Blogging: ten independent blog slots, 200-word minimum, KES 100 per Kenyan blog.
-- Run as a NEW QUERY in Supabase SQL Editor after this migration is committed.
-- Availability and completion dates use Africa/Nairobi.

create table if not exists public.writing_blog_rewards (
  country text not null,
  currency text not null,
  reward_amount numeric(12,2) not null default 0 check (reward_amount >= 0),
  is_active boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (country,currency)
);

create table if not exists public.writing_blog_submissions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  slot_number smallint not null check (slot_number between 1 and 10),
  schedule_date date not null default ((now() at time zone 'Africa/Nairobi')::date),
  blog_text text not null default '',
  claimed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint writing_blog_user_slot_day_unique unique (user_id,slot_number,schedule_date)
);

create index if not exists writing_blog_submissions_user_day_idx
  on public.writing_blog_submissions(user_id,schedule_date,slot_number);

alter table public.writing_blog_rewards enable row level security;
alter table public.writing_blog_submissions enable row level security;

drop policy if exists "Members read active writing blog rewards" on public.writing_blog_rewards;
create policy "Members read active writing blog rewards"
  on public.writing_blog_rewards for select to authenticated
  using (is_active=true);

drop policy if exists "Admins manage writing blog rewards" on public.writing_blog_rewards;
create policy "Admins manage writing blog rewards"
  on public.writing_blog_rewards for all to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id=auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id=auth.uid()));

drop policy if exists "Members read own writing blogs" on public.writing_blog_submissions;
create policy "Members read own writing blogs"
  on public.writing_blog_submissions for select to authenticated
  using (user_id=auth.uid());

drop policy if exists "Members save own unclaimed writing blogs" on public.writing_blog_submissions;
create policy "Members save own unclaimed writing blogs"
  on public.writing_blog_submissions for insert to authenticated
  with check (
    user_id=auth.uid()
    and claimed_at is null
    and schedule_date=(now() at time zone 'Africa/Nairobi')::date
    and exists (select 1 from public.profiles p where p.id=auth.uid() and p.account_status='active')
    and exists (
      select 1 from public.task_weekly_schedule s
      where s.task_key='writing_blogging' and s.is_active
        and extract(dow from (now() at time zone 'Africa/Nairobi'))::integer=any(s.days_of_week)
    )
  );

drop policy if exists "Members update own unclaimed writing blogs" on public.writing_blog_submissions;
create policy "Members update own unclaimed writing blogs"
  on public.writing_blog_submissions for update to authenticated
  using (
    user_id=auth.uid()
    and claimed_at is null
    and schedule_date=(now() at time zone 'Africa/Nairobi')::date
    and exists (select 1 from public.profiles p where p.id=auth.uid() and p.account_status='active')
    and exists (
      select 1 from public.task_weekly_schedule s
      where s.task_key='writing_blogging' and s.is_active
        and extract(dow from (now() at time zone 'Africa/Nairobi'))::integer=any(s.days_of_week)
    )
  )
  with check (
    user_id=auth.uid()
    and claimed_at is null
    and schedule_date=(now() at time zone 'Africa/Nairobi')::date
    and exists (select 1 from public.profiles p where p.id=auth.uid() and p.account_status='active')
    and exists (
      select 1 from public.task_weekly_schedule s
      where s.task_key='writing_blogging' and s.is_active
        and extract(dow from (now() at time zone 'Africa/Nairobi'))::integer=any(s.days_of_week)
    )
  );

create or replace function public.claim_writing_blog_reward(p_submission_id uuid)
returns table(reward_amount numeric,currency text,wallet_type text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_submission public.writing_blog_submissions%rowtype;
  v_country text;
  v_currency text;
  v_amount numeric(12,2);
  v_words integer;
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_inserted integer;
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;

  select * into v_submission
  from public.writing_blog_submissions
  where id=p_submission_id and user_id=auth.uid()
  for update;

  if not found then raise exception 'Blog submission not found.'; end if;
  if v_submission.claimed_at is not null then raise exception 'This blog reward has already been claimed.'; end if;
  if v_submission.schedule_date<>v_today then raise exception 'This blog belongs to a previous timetable session. Please continue on the next scheduled day.'; end if;

  if not exists (
    select 1 from public.task_weekly_schedule s
    where s.task_key='writing_blogging' and s.is_active
      and extract(dow from v_today)::integer=any(s.days_of_week)
  ) then
    raise exception 'Writing & Blogging is not scheduled for today. Please return on the next scheduled day.';
  end if;

  v_words := case
    when length(trim(coalesce(v_submission.blog_text,'')))=0 then 0
    else cardinality(regexp_split_to_array(trim(v_submission.blog_text), E'\\s+'))
  end;
  if v_words<200 then raise exception 'Please write at least 200 words before claiming this blog reward.'; end if;

  select p.country,upper(coalesce(p.currency,'KES'))
    into v_country,v_currency
  from public.profiles p
  where p.id=auth.uid() and p.account_status='active';

  if v_country is null then raise exception 'Your account must be active to claim a writing reward.'; end if;

  select r.reward_amount into v_amount
  from public.writing_blog_rewards r
  where lower(r.country)=lower(v_country)
    and upper(r.currency)=v_currency
    and r.is_active=true;

  if v_amount is null or v_amount<=0 then
    raise exception 'Writing & Blogging rewards are not configured for your country and currency yet.';
  end if;

  insert into public.task_schedule_completions(user_id,task_key,item_key,schedule_date,source_table,source_id)
  values (auth.uid(),'writing_blogging','blog-'||v_submission.slot_number::text,v_today,'writing_blog_submissions',v_submission.id)
  on conflict on constraint task_schedule_completion_unique do nothing;
  get diagnostics v_inserted=row_count;
  if v_inserted=0 then raise exception 'You have already completed this blog in the current timetable session.'; end if;

  insert into public.wallet_transactions(user_id,wallet_type,transaction_type,amount,currency,description,idempotency_key)
  values (auth.uid(),'writing_blogging','task_reward',v_amount,v_currency,
    'Writing & Blogging reward — Blog '||v_submission.slot_number,
    'writing_blog_reward:'||v_submission.id::text)
  on conflict (idempotency_key) do nothing;
  if not found then raise exception 'This blog reward has already been credited.'; end if;

  insert into public.wallet_accounts(user_id,wallet_type,balance,currency)
  values (auth.uid(),'writing_blogging',v_amount,v_currency)
  on conflict on constraint wallet_accounts_user_id_wallet_type_key
  do update set balance=public.wallet_accounts.balance+excluded.balance,
                currency=excluded.currency,updated_at=now();

  update public.writing_blog_submissions
  set claimed_at=now(),updated_at=now()
  where id=v_submission.id;

  return query select v_amount,v_currency,'writing_blogging'::text;
end;
$$;

revoke all on function public.claim_writing_blog_reward(uuid) from public,anon;
grant execute on function public.claim_writing_blog_reward(uuid) to authenticated;

-- Writing & Blogging appears on Wednesday in the existing NovaHub weekly timetable.
insert into public.task_weekly_schedule(task_key,task_label,days_of_week,is_active)
values ('writing_blogging','Writing & Blogging',array[3]::smallint[],true)
on conflict (task_key) do nothing;

-- Kenya reward configuration: KES 100 for each eligible 200+ word blog.
insert into public.writing_blog_rewards(country,currency,reward_amount,is_active)
values ('Kenya','KES',100,true)
on conflict (country,currency)
do update set reward_amount=excluded.reward_amount,
              is_active=true,
              updated_at=now();
