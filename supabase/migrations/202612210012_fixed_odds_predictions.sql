-- NovaHub Fixed Odds: free sports predictions only. No stakes, wallet debits or payouts.
create table if not exists public.fixed_odds_matches (
 id uuid primary key default gen_random_uuid(),
 competition text not null,
 home_team text not null,
 away_team text not null,
 kickoff_at timestamptz not null,
 odds_home numeric(10,2) not null check (odds_home > 1),
 odds_draw numeric(10,2) not null check (odds_draw > 1),
 odds_away numeric(10,2) not null check (odds_away > 1),
 suggested_pick text check (suggested_pick in ('home','draw','away')),
 prediction_note text,
 status text not null default 'upcoming' check (status in ('upcoming','live','finished','cancelled')),
 result text check (result in ('home','draw','away')),
 created_by uuid references auth.users(id) on delete set null default auth.uid(),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 constraint fixed_odds_finished_result check (status <> 'finished' or result is not null)
);
create index if not exists fixed_odds_matches_kickoff_idx on public.fixed_odds_matches(kickoff_at);
create index if not exists fixed_odds_matches_status_idx on public.fixed_odds_matches(status);

create table if not exists public.fixed_odds_picks (
 id uuid primary key default gen_random_uuid(),
 match_id uuid not null references public.fixed_odds_matches(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
 selection text not null check (selection in ('home','draw','away')),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(user_id,match_id)
);
create index if not exists fixed_odds_picks_user_idx on public.fixed_odds_picks(user_id,created_at desc);

alter table public.fixed_odds_matches enable row level security;
alter table public.fixed_odds_picks enable row level security;

drop policy if exists "Members can view fixed odds matches" on public.fixed_odds_matches;
create policy "Members can view fixed odds matches"
 on public.fixed_odds_matches for select to authenticated using (true);

drop policy if exists "Admins manage fixed odds matches" on public.fixed_odds_matches;
create policy "Admins manage fixed odds matches"
 on public.fixed_odds_matches for all to authenticated
 using (exists(select 1 from public.admin_users a where a.user_id=auth.uid()))
 with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));

drop policy if exists "Members view own fixed odds picks" on public.fixed_odds_picks;
create policy "Members view own fixed odds picks"
 on public.fixed_odds_picks for select to authenticated using (user_id=auth.uid());

drop policy if exists "Members save own upcoming fixed odds picks" on public.fixed_odds_picks;
create policy "Members save own upcoming fixed odds picks"
 on public.fixed_odds_picks for insert to authenticated
 with check (
  user_id=auth.uid()
  and exists(
   select 1 from public.profiles p
   where p.id=auth.uid() and p.account_status='active'
  )
  and exists(
   select 1 from public.fixed_odds_matches m
   where m.id=match_id and m.status='upcoming' and m.kickoff_at>now()
  )
 );

drop policy if exists "Members update own picks before kickoff" on public.fixed_odds_picks;
create policy "Members update own picks before kickoff"
 on public.fixed_odds_picks for update to authenticated
 using (
  user_id=auth.uid()
  and exists(select 1 from public.fixed_odds_matches m where m.id=match_id and m.status='upcoming' and m.kickoff_at>now())
 )
 with check (
  user_id=auth.uid()
  and exists(select 1 from public.fixed_odds_matches m where m.id=match_id and m.status='upcoming' and m.kickoff_at>now())
 );

grant select on public.fixed_odds_matches to authenticated;
grant insert,update,delete on public.fixed_odds_matches to authenticated;
grant select,insert,update on public.fixed_odds_picks to authenticated;
