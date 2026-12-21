-- NovaHub online Tic-Tac-Toe discovery and cancellation.
-- Run as a NEW QUERY in Supabase SQL Editor after the first Games migration.

create or replace function public.get_open_ttt_challenges()
returns table(match_id uuid, host_username text, created_at timestamptz)
language sql
security definer
stable
set search_path = ''
as $$
  select g.id, p.username, g.created_at
  from public.game_matches g
  join public.profiles p on p.id = g.player_x
  where g.game_type = 'tic_tac_toe'
    and g.status = 'waiting'
    and g.player_o is null
    and g.player_x <> auth.uid()
  order by g.created_at asc
  limit 50;
$$;

create or replace function public.cancel_ttt_challenge(p_match_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.game_matches
  set status = 'cancelled', updated_at = now()
  where id = p_match_id
    and game_type = 'tic_tac_toe'
    and player_x = auth.uid()
    and status = 'waiting'
    and player_o is null;

  return found;
end;
$$;

revoke all on function public.get_open_ttt_challenges() from public, anon;
revoke all on function public.cancel_ttt_challenge(uuid) from public, anon;
grant execute on function public.get_open_ttt_challenges() to authenticated;
grant execute on function public.cancel_ttt_challenge(uuid) to authenticated;
