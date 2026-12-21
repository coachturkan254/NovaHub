import { Chess } from "https://cdn.jsdelivr.net/npm/chess.js@1.4.0/+esm";

const $ = id => document.getElementById(id);
const panel = $("games-chess-panel");
const openButton = $("games-open-chess");
if (!panel || !openButton) {
  console.warn("NovaHub Chess UI is not present on this page.");
} else {
  const game = new Chess();
  const board = $("games-chess-board");
  const status = $("games-chess-status");
  const resetButton = $("games-chess-reset");
  const closeButton = $("games-chess-close");
  const pieces = { w:{k:"♔",q:"♕",r:"♖",b:"♗",n:"♘",p:"♙"}, b:{k:"♚",q:"♛",r:"♜",b:"♝",n:"♞",p:"♟"} };
  const values = { p:100,n:320,b:330,r:500,q:900,k:20000 };
  let selected = null;
  let targets = [];

  function message(text) { status.textContent = text; }
  function finishMessage() {
    if (game.isCheckmate()) return message(game.turn()==="w" ? "Checkmate — Computer wins." : "Checkmate — You win!");
    if (game.isDraw()) return message("Game drawn.");
    if (game.isCheck()) return message(game.turn()==="w" ? "Your king is in check. Make a safe move." : "Computer is in check.");
    message(game.turn()==="w" ? "Your turn — White to move." : "Computer is thinking…");
  }
  function render() {
    const matrix = game.board();
    board.innerHTML = "";
    for (let r=0;r<8;r++) for (let c=0;c<8;c++) {
      const square = String.fromCharCode(97+c)+(8-r);
      const piece = matrix[r][c];
      const button = document.createElement("button");
      button.type = "button";
      button.className = "chess-square "+((r+c)%2 ? "dark" : "light");
      button.setAttribute("aria-label", square+(piece ? " "+(piece.color==="w"?"white ":"black ")+piece.type : ""));
      if (selected===square) button.classList.add("selected");
      if (targets.some(m=>m.to===square)) button.classList.add("legal");
      if (piece) {
        const span = document.createElement("span");
        span.className = "chess-piece "+(piece.color==="w"?"white-piece":"black-piece");
        span.textContent = pieces[piece.color][piece.type];
        button.appendChild(span);
      }
      button.addEventListener("click",()=>onSquare(square));
      board.appendChild(button);
    }
    finishMessage();
  }
  function onSquare(square) {
    if (game.isGameOver() || game.turn()!=="w") return;
    const piece = game.get(square);
    if (selected && targets.some(m=>m.to===square)) {
      try { game.move({from:selected,to:square,promotion:"q"}); }
      catch (e) { console.warn(e); }
      selected=null; targets=[]; render();
      if (!game.isGameOver()) window.setTimeout(computerMove,180);
      return;
    }
    if (piece && piece.color==="w") {
      selected=square;
      targets=game.moves({square,verbose:true});
    } else { selected=null; targets=[]; }
    render();
  }
  function evaluate() {
    let score=0;
    for (const row of game.board()) for (const p of row) if (p) score += (p.color==="b"?1:-1)*values[p.type];
    return score;
  }
  function minimax(depth, alpha, beta) {
    if (depth===0 || game.isGameOver()) return evaluate();
    const maximizing = game.turn()==="b";
    let best = maximizing ? -Infinity : Infinity;
    const moves = game.moves({verbose:true});
    for (const move of moves) {
      game.move({from:move.from,to:move.to,promotion:move.promotion||"q"});
      const score=minimax(depth-1,alpha,beta);
      game.undo();
      if (maximizing) { best=Math.max(best,score); alpha=Math.max(alpha,best); }
      else { best=Math.min(best,score); beta=Math.min(beta,best); }
      if (beta<=alpha) break;
    }
    return best;
  }
  function computerMove() {
    if (game.isGameOver() || game.turn()!=="b") return;
    let best=-Infinity, choices=[];
    for (const move of game.moves({verbose:true})) {
      game.move({from:move.from,to:move.to,promotion:move.promotion||"q"});
      const score=minimax(1,-Infinity,Infinity);
      game.undo();
      if (score>best) {best=score;choices=[move];}
      else if (score===best) choices.push(move);
    }
    if (!choices.length) return;
    const move=choices[Math.floor(Math.random()*choices.length)];
    game.move({from:move.from,to:move.to,promotion:move.promotion||"q"});
    selected=null;targets=[];render();
  }
  function newGame() {
    game.reset();selected=null;targets=[];render();
  }
  openButton.addEventListener("click",()=>{panel.hidden=false;newGame();panel.scrollIntoView({behavior:"smooth",block:"start"});});
  closeButton.addEventListener("click",()=>{panel.hidden=true;});
  resetButton.addEventListener("click",newGame);
  render();
}
