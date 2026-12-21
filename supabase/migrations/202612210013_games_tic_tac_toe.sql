-- NovaHub Games: secure Tic-Tac-Toe challenges and non-cash game points.
-- Run this as a NEW QUERY in the Supabase SQL Editor after the GitHub migration is deployed.

create table if not exists public.game_matches (
  id uuid primary key default gen_random_uuid(),
  game_type text not null default 'tic_tac_toe'
    check (game_type in ('tic_tac_toe','chess','draughts')),
  player_x uuid not null references auth.users(id) on delete cascade,
  player_o uuid references auth.users(id) on delete set null,
  board text[] not null default array['','','','','','','','','']::text[]
    check (cardinality(board) = 9),
  next_turn text not null default 'X' check (next_turn in ('X','O')),
  status text not null default 'waiting'
    check (status in ('waiting','active','completed','cancelled')),
  outcome text check (outcome in ('x_win','o_win','draw')),
  winner_user_id uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  finished_at timestamptz,
  constraint game_matches_distinct_players check (player_o is null or player_o <> player_x),
  constraint game_matches_outcome_consistency check (
    (status = 'completed' and outcome is not null)
    or (status <> 'completed' and outcome is null)
  )
);

create index if not exists game_matches_player_x_created_idx
  on public.game_matches(player_x, created_at desc);
create index if not exists game_matches_player_o_created_idx
  on public.game_matches(player_o, created_at desc);
create index if not exists game_matches_open_idx
  on public.game_matches(status, game_type, created_at desc);

create table if not exists public.game_point_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  match_id uuid not null references public.game_matches(id) on delete cascade,
  points integer not null check (points > 0),
  reason text not null check (reason in ('win','draw','daily_challenge')),
  created_at timestamptz not null default now(),
  unique (user_id, match_id, reason)
);

create index if not exists game_point_transactions_user_created_idx
  on public.game_point_transactions(user_id, created_at desc);

alter table public.game_matches enable row level security;
alter table public.game_point_transactions enable row level security;

drop policy if exists "Members read their own game matches" on public.game_matches;
create policy "Members read their own game matches"
  on public.game_matches for select to authenticated
  using (player_x = auth.uid() or player_o = auth.uid());

drop policy if exists "Members read their own game points" on public.game_point_transactions;
create policy "Members read their own game points"
  on public.game_point_transactions for select to authenticated
  using (user_id = auth.uid());

create or replace function public.create_ttt_challenge()
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_status text;
  v_match uuid;
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;

  select p.account_status into v_status
  from public.profiles p where p.id = v_user;
  if v_status is distinct from 'active' then
    raise exception 'Your account must be active to play online games.';
  end if;

  insert into public.game_matches(game_type, player_x, status)
  values ('tic_tac_toe', v_user, 'waiting')
  returning id into v_match;

  return v_match;
end;
$$;

create or replace function public.join_ttt_challenge(p_match_id uuid)
returns table(match_id uuid, player_x uuid, player_o uuid, status text, board text[], next_turn text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_status text;
  v_match public.game_matches%rowtype;
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;
  select p.account_status into v_status from public.profiles p where p.id = v_user;
  if v_status is distinct from 'active' then raise exception 'Your account must be active to play online games.'; end if;

  select * into v_match from public.game_matches
  where id = p_match_id and game_type = 'tic_tac_toe'
  for update;

  if not found then raise exception 'This game invitation is no longer available.'; end if;
  if v_match.player_x = v_user then raise exception 'You cannot join your own challenge.'; end if;
  if v_match.status <> 'waiting' or v_match.player_o is not null then
    raise exception 'This challenge has already been accepted or closed.';
  end if;

  update public.game_matches
  set player_o = v_user, status = 'active', updated_at = now()
  where id = p_match_id
  returning * into v_match;

  return query select v_match.id,v_match.player_x,v_match.player_o,v_match.status,v_match.board,v_match.next_turn;
end;
$$;

create or replace function public.play_ttt_move(p_match_id uuid, p_cell integer)
returns table(match_id uuid, board text[], status text, next_turn text, outcome text, winner_user_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_match public.game_matches%rowtype;
  v_symbol text;
  v_board text[];
  v_winner text;
  v_lines integer[][] := array[
    array[1,2,3],array[4,5,6],array[7,8,9],
    array[1,4,7],array[2,5,8],array[3,6,9],
    array[1,5,9],array[3,5,7]
  ];
  v_line integer[];
  v_has_line boolean := false;
  v_draw boolean := false;
  v_winner_user uuid;
begin
  if v_user is null then raise exception 'Please sign in again.'; end if;
  if p_cell < 1 or p_cell > 9 then raise exception 'Choose a valid square.'; end if;

  select * into v_match from public.game_matches
  where id = p_match_id and game_type = 'tic_tac_toe'
  for update;

  if not found then raise exception 'Game not found.'; end if;
  if v_match.status <> 'active' then raise exception 'This game is not active.'; end if;

  if v_match.player_x = v_user then
    v_symbol := 'X';
  elsif v_match.player_o = v_user then
    v_symbol := 'O';
  else
    raise exception 'You are not a player in this game.';
  end if;

  if v_match.next_turn <> v_symbol then raise exception 'It is not your turn.'; end if;
  v_board := v_match.board;
  if v_board[p_cell] <> '' then raise exception 'That square is already occupied.'; end if;

  v_board[p_cell] := v_symbol;
  foreach v_line slice 1 in array v_lines loop
    if v_board[v_line[1]] <> ''
       and v_board[v_line[1]] = v_board[v_line[2]]
       and v_board[v_line[2]] = v_board[v_line[3]] then
      v_has_line := true;
      v_winner := v_board[v_line[1]];
      exit;
    end if;
  end loop;

  if v_has_line then
    v_winner_user := case when v_winner = 'X' then v_match.player_x else v_match.player_o end;
    update public.game_matches
    set board = v_board, status = 'completed',
        outcome = case when v_winner = 'X' then 'x_win' else 'o_win' end,
        winner_user_id = v_winner_user, finished_at = now(), updated_at = now()
    where id = p_match_id returning * into v_match;

    insert into public.game_point_transactions(user_id,match_id,points,reason)
    values (v_winner_user,p_match_id,10,'win')
    on conflict (user_id,match_id,reason) do nothing;

  else
    v_draw := not exists (select 1 from unnest(v_board) as square where square = '');
    if v_draw then
      update public.game_matches
      set board = v_board, status = 'completed', outcome = 'draw',
          finished_at = now(), updated_at = now()
      where id = p_match_id returning * into v_match;

      insert into public.game_point_transactions(user_id,match_id,points,reason)
      values (v_match.player_x,p_match_id,5,'draw'),
             (v_match.player_o,p_match_id,5,'draw')
      on conflict (user_id,match_id,reason) do nothing;
    else
      update public.game_matches
      set board = v_board, next_turn = case when v_symbol = 'X' then 'O' else 'X' end,
          updated_at = now()
      where id = p_match_id returning * into v_match;
    end if;
  end if;

  return query select v_match.id,v_match.board,v_match.status,v_match.next_turn,v_match.outcome,v_match.winner_user_id;
end;
$$;

create or replace function public.get_my_game_points()
returns bigint
language sql
security definer
stable
set search_path = ''
as $$
  select coalesce(sum(g.points),0)::bigint
  from public.game_point_transactions g
  where g.user_id = auth.uid();
$$;

create or replace function public.get_game_leaderboard(p_limit integer default 20)
returns table(username text, total_points bigint, wins bigint)
language sql
security definer
stable
set search_path = ''
as $$
  select p.username,
         coalesce(sum(g.points),0)::bigint as total_points,
         count(*) filter (where g.reason = 'win')::bigint as wins
  from public.game_point_transactions g
  join public.profiles p on p.id = g.user_id
  group by p.id,p.username
  order by total_points desc,wins desc,p.username asc
  limit greatest(1,least(coalesce(p_limit,20),100));
$$;

revoke all on function public.create_ttt_challenge() from public, anon;
revoke all on function public.join_ttt_challenge(uuid) from public, anon;
revoke all on function public.play_ttt_move(uuid,integer) from public, anon;
revoke all on function public.get_my_game_points() from public, anon;
revoke all on function public.get_game_leaderboard(integer) from public, anon;

grant execute on function public.create_ttt_challenge() to authenticated;
grant execute on function public.join_ttt_challenge(uuid) to authenticated;
grant execute on function public.play_ttt_move(uuid,integer) to authenticated;
grant execute on function public.get_my_game_points() to authenticated;
grant execute on function public.get_game_leaderboard(integer) to authenticated;
