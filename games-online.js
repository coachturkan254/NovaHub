import { supabase } from "./supabase.js";

const $ = (id) => document.getElementById(id);
const escapeHtml = (value) => String(value ?? "").replace(/[&<>"']/g, (ch) => ({
  "&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"
}[ch]));

let userId = null;
let activeMatchId = null;
let activeMatch = null;
let pollHandle = null;
let loading = false;

function message(text) {
  const node = $("games-online-message");
  if (node) node.textContent = text;
}

async function getUser() {
  const { data, error } = await supabase.auth.getUser();
  if (error) throw error;
  if (!data.user) throw new Error("Please sign in again to play online.");
  userId = data.user.id;
  return data.user;
}

async function loadPointsAndLeaderboard() {
  const [pointsResult, boardResult] = await Promise.all([
    supabase.rpc("get_my_game_points"),
    supabase.rpc("get_game_leaderboard", { p_limit: 10 })
  ]);
  if (pointsResult.error) throw pointsResult.error;
  if (boardResult.error) throw boardResult.error;
  $("games-total-points").textContent = String(pointsResult.data ?? 0);
  const rows = boardResult.data || [];
  $("games-leaderboard").innerHTML = rows.length
    ? rows.map((row, index) => `<div class="games-online-rank"><span>#${index + 1}</span><strong>${escapeHtml(row.username || "NovaHub member")}</strong><span><b>${Number(row.total_points) || 0}</b> pts <small>· ${Number(row.wins) || 0} wins</small></span></div>`).join("")
    : '<div class="games-online-empty">No official game scores yet. Complete an online match to appear here.</div>';
}

async function loadChallenges() {
  const list = $("games-open-challenges");
  if (!list) return;
  const { data, error } = await supabase.rpc("get_open_ttt_challenges");
  if (error) throw error;
  const rows = data || [];
  list.innerHTML = rows.length ? rows.map((row) => `
    <div class="games-online-row">
      <div><strong>${escapeHtml(row.host_username || "NovaHub member")}</strong><small>Waiting for an opponent · Tic-Tac-Toe</small></div>
      <button class="game-launch-button" type="button" data-join-match="${escapeHtml(row.match_id)}">Join game</button>
    </div>`).join("") : '<div class="games-online-empty">No open challenges right now. Create one and invite another member to join.</div>';
}

async function refreshGames() {
  if (loading) return;
  loading = true;
  try {
    await getUser();
    await Promise.all([loadChallenges(), loadPointsAndLeaderboard()]);
    message("Online challenges are up to date.");
  } catch (error) {
    message(error.message || "Could not load online games.");
  } finally {
    loading = false;
  }
}

function stopPolling() {
  if (pollHandle) clearInterval(pollHandle);
  pollHandle = null;
}

function openMatchPanel() {
  $("games-online-match").hidden = false;
  $("games-online-match").scrollIntoView({ behavior: "smooth", block: "nearest" });
}

function closeMatchPanel() {
  stopPolling();
  $("games-online-match").hidden = true;
  activeMatchId = null;
  activeMatch = null;
}

function renderMatch(match) {
  activeMatch = match;
  const panel = $("games-online-match");
  panel.hidden = false;
  const isHost = match.player_x === userId;
  const symbol = isHost ? "X" : "O";
  const waiting = match.status === "waiting";
  $("games-online-title").textContent = "Tic-Tac-Toe · " + (waiting ? "Challenge created" : "Online match");
  $("games-online-subtitle").textContent = waiting
    ? "Your challenge is waiting for another member."
    : "You are playing as " + symbol + ".";
  const board = Array.isArray(match.board) ? match.board : Array(9).fill("");
  const myTurn = match.status === "active" && match.next_turn === symbol;
  [...$("games-online-board").querySelectorAll("button")].forEach((button, index) => {
    const value = board[index] || "";
    button.textContent = value;
    button.disabled = !myTurn || !!value;
    button.setAttribute("aria-label", "Square " + (index + 1) + (value ? ", " + value : " empty"));
  });
  let statusText = waiting ? "Waiting for an opponent to join…" :
    match.status === "completed" ? (match.outcome === "draw" ? "Game ended in a draw. Both players earned 5 points." :
      (match.winner_user_id === userId ? "You won! 10 game points awarded." : "Your opponent won. Keep practising!") ) :
    match.status === "cancelled" ? "This challenge was cancelled." :
    myTurn ? "Your turn (" + symbol + ")." : "Opponent's turn. Waiting for their move…";
  $("games-online-status").textContent = statusText;
  $("games-online-result").textContent = match.status === "completed"
    ? "Official game points are competition-only and never enter your wallet."
    : match.status === "waiting" && isHost ? "You can cancel this challenge while it is waiting." : "";
  $("games-online-leave").textContent = waiting && isHost ? "Cancel challenge" : "Back to challenges";
}

async function fetchMatch() {
  if (!activeMatchId) return;
  const { data, error } = await supabase.from("game_matches").select("*").eq("id", activeMatchId).single();
  if (error) throw error;
  renderMatch(data);
  if (data.status === "completed" || data.status === "cancelled") {
    stopPolling();
    await loadPointsAndLeaderboard();
    await loadChallenges();
  }
}

async function createChallenge() {
  const button = $("games-create-online");
  button.disabled = true;
  try {
    await getUser();
    const { data, error } = await supabase.rpc("create_ttt_challenge");
    if (error) throw error;
    activeMatchId = data;
    openMatchPanel();
    await fetchMatch();
    stopPolling();
    pollHandle = setInterval(() => fetchMatch().catch((err) => {
      $("games-online-status").textContent = err.message || "Unable to refresh this match.";
    }), 3000);
    await loadChallenges();
    message("Challenge created. Keep this screen open while another member joins.");
  } catch (error) {
    message(error.message || "Could not create a challenge.");
  } finally {
    button.disabled = false;
  }
}

async function joinChallenge(matchId) {
  try {
    await getUser();
    const { error } = await supabase.rpc("join_ttt_challenge", { p_match_id: matchId });
    if (error) throw error;
    activeMatchId = matchId;
    openMatchPanel();
    await fetchMatch();
    stopPolling();
    pollHandle = setInterval(() => fetchMatch().catch((err) => {
      $("games-online-status").textContent = err.message || "Unable to refresh this match.";
    }), 3000);
    await loadChallenges();
    message("You joined the game. Make your move when it is your turn.");
  } catch (error) {
    message(error.message || "Could not join that challenge. Refresh the list and try another.");
    await loadChallenges().catch(() => {});
  }
}

async function playMove(cellIndex) {
  if (!activeMatchId || !activeMatch || activeMatch.status !== "active") return;
  const symbol = activeMatch.player_x === userId ? "X" : "O";
  if (activeMatch.next_turn !== symbol) return;
  const button = $("games-online-board").querySelector('[data-online-cell="' + cellIndex + '"]');
  if (button) button.disabled = true;
  try {
    const { error } = await supabase.rpc("play_ttt_move", {
      p_match_id: activeMatchId,
      p_cell: cellIndex + 1
    });
    if (error) throw error;
    await fetchMatch();
  } catch (error) {
    $("games-online-status").textContent = error.message || "Move could not be submitted.";
    await fetchMatch().catch(() => {});
  }
}

async function leaveOrCancel() {
  if (!activeMatchId) return closeMatchPanel();
  if (activeMatch?.status === "waiting" && activeMatch.player_x === userId) {
    const { data, error } = await supabase.rpc("cancel_ttt_challenge", { p_match_id: activeMatchId });
    if (error) {
      $("games-online-status").textContent = error.message || "Could not cancel challenge.";
      return;
    }
    if (!data) {
      $("games-online-status").textContent = "This challenge can no longer be cancelled.";
      return;
    }
  }
  closeMatchPanel();
  await refreshGames();
}

$("games-create-online")?.addEventListener("click", createChallenge);
$("games-refresh-online")?.addEventListener("click", refreshGames);
$("games-open-challenges")?.addEventListener("click", (event) => {
  const button = event.target.closest("[data-join-match]");
  if (button) joinChallenge(button.dataset.joinMatch);
});
$("games-online-board")?.addEventListener("click", (event) => {
  const button = event.target.closest("[data-online-cell]");
  if (button && !button.disabled) playMove(Number(button.dataset.onlineCell));
});
$("games-online-leave")?.addEventListener("click", leaveOrCancel);
$("games-online-close")?.addEventListener("click", leaveOrCancel);

document.querySelectorAll('[data-view="games"]').forEach((button) => {
  button.addEventListener("click", () => {
    closeMatchPanel();
    refreshGames();
  });
});
