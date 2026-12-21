const $ = id => document.getElementById(id);
const panel = $("games-draughts-panel");
const openButton = $("games-open-draughts");
if (!panel || !openButton) {
  console.warn("NovaHub Draughts UI is not present on this page.");
} else {
  const boardEl = $("games-draughts-board");
  const statusEl = $("games-draughts-status");
  const resetButton = $("games-draughts-reset");
  const closeButton = $("games-draughts-close");
  let board, selected=null, legal=[], forcedFrom=null, turn="red", over=false;
  const dirs = piece => piece.king ? [-1,1] : [piece.side==="red" ? -1 : 1];

  function initialBoard() {
    const b=Array.from({length:8},()=>Array(8).fill(null));
    for(let r=0;r<3;r++) for(let c=0;c<8;c++) if((r+c)%2===1) b[r][c]={side:"black",king:false};
    for(let r=5;r<8;r++) for(let c=0;c<8;c++) if((r+c)%2===1) b[r][c]={side:"red",king:false};
    return b;
  }
  function clone(b){return b.map(row=>row.map(p=>p?{...p}:null));}
  function inside(r,c){return r>=0&&r<8&&c>=0&&c<8;}
  function captureMoves(b,r,c,p,path=[],taken=[]) {
    const results=[];
    for(const dr of dirs(p)) for(const dc of [-1,1]) {
      const mr=r+dr, mc=c+dc, tr=r+2*dr, tc=c+2*dc;
      if(!inside(tr,tc)||!b[mr]?.[mc]||b[mr][mc].side===p.side||b[tr][tc]) continue;
      const next=clone(b), moving={...p};
      next[r][c]=null; next[mr][mc]=null;
      if(!moving.king && ((moving.side==="red"&&tr===0)||(moving.side==="black"&&tr===7))) moving.king=true;
      next[tr][tc]=moving;
      const nextPath=[...path,{r:tr,c:tc}], nextTaken=[...taken,{r:mr,c:mc}];
      if(!p.king&&moving.king) {
        results.push({from:path.length?null:{r,c},to:{r:tr,c:tc},path:nextPath,captures:nextTaken,kinged:true});
        continue;
      }
      const more=captureMoves(next,tr,tc,moving,nextPath,nextTaken);
      if(more.length) results.push(...more);
      else results.push({from:path.length?null:{r,c},to:{r:tr,c:tc},path:nextPath,captures:nextTaken,kinged:false});
    }
    return results;
  }
  function allMoves(b,side) {
    const captures=[];
    for(let r=0;r<8;r++) for(let c=0;c<8;c++) {
      const p=b[r][c];
      if(p&&p.side===side) captures.push(...captureMoves(b,r,c,p).map(m=>({...m,from:{r,c}})));
    }
    if(captures.length) return captures;
    const moves=[];
    for(let r=0;r<8;r++) for(let c=0;c<8;c++) {
      const p=b[r][c]; if(!p||p.side!==side) continue;
      for(const dr of dirs(p)) for(const dc of [-1,1]) {
        const nr=r+dr,nc=c+dc;
        if(inside(nr,nc)&&!b[nr][nc]) moves.push({from:{r,c},to:{r:nr,c:nc},path:[{r:nr,c:nc}],captures:[],kinged:false});
      }
    }
    return moves;
  }
  function same(a,b){return a&&b&&a.r===b.r&&a.c===b.c;}
  function setStatus(t){statusEl.textContent=t;}
  function render() {
    boardEl.innerHTML="";
    const destinations=legal.map(m=>m.to);
    for(let r=0;r<8;r++) for(let c=0;c<8;c++) {
      const sq=document.createElement("button"); sq.type="button";
      sq.className="draughts-square "+((r+c)%2?"playable":"unplayable");
      if(selected&&same(selected,{r,c})) sq.classList.add("selected");
      if(destinations.some(d=>same(d,{r,c}))) sq.classList.add("target");
      const p=board[r][c];
      if(p) {
        const piece=document.createElement("span");
        piece.className="draughts-piece "+p.side+(p.king?" crowned":"");
        piece.textContent=p.king?"♛":"";
        sq.appendChild(piece);
      }
      sq.setAttribute("aria-label",String.fromCharCode(97+c)+(8-r)+(p?" "+p.side+(p.king?" king":" piece"):""));
      sq.addEventListener("click",()=>tap(r,c));
      boardEl.appendChild(sq);
    }
  }
  function endCheck(nextSide) {
    const remaining=board.flat().filter(p=>p?.side===nextSide).length;
    if(!remaining||!allMoves(board,nextSide).length) {
      over=true;
      setStatus(nextSide==="black" ? "You win!" : "Game over — Computer wins.");
      return true;
    }
    return false;
  }
  function apply(move) {
    const p=board[move.from.r][move.from.c];
    board[move.from.r][move.from.c]=null;
    for(const cap of move.captures) board[cap.r][cap.c]=null;
    const end=move.to;
    const moving={...p};
    if(!moving.king&&((moving.side==="red"&&end.r===0)||(moving.side==="black"&&end.r===7))) moving.king=true;
    board[end.r][end.c]=moving;
    return {r:end.r,c:end.c};
  }
  function tap(r,c) {
    if(over||turn!=="red") return;
    const chosen=legal.find(m=>same(m.to,{r,c})&&(!selected||same(m.from||selected,selected)));
    if(chosen) {
      const origin=chosen.from||selected;
      const move={...chosen,from:origin};
      const at=apply(move);
      if(endCheck("black")){render();return;}
      if(move.captures.length&& !move.kinged) {
        const continuations=captureMoves(board,at.r,at.c,board[at.r][at.c]).map(m=>({...m,from:at}));
        if(continuations.length){selected=at;forcedFrom=at;legal=continuations;setStatus("Continue your capture — another jump is available.");render();return;}
      }
      selected=null;forcedFrom=null;turn="black";legal=[];render();setStatus("Computer is thinking…");
      window.setTimeout(computerTurn,250);return;
    }
    const p=board[r][c];
    if(p&&p.side==="red"&&(!forcedFrom||same(forcedFrom,{r,c}))) {
      selected={r,c};
      legal=allMoves(board,"red").filter(m=>same(m.from,selected));
      render();
      setStatus(legal.some(m=>m.captures.length)?"Capture is compulsory — choose a highlighted landing square.":"Your turn — choose a highlighted square.");
    } else if(!forcedFrom) {selected=null;legal=allMoves(board,"red");render();setStatus("Your turn — Red moves first.");}
  }
  function scoreMove(m) {
    let score=m.captures.length*100+(m.kinged?35:0);
    score+=(m.to.r===0?4:0);
    score+=Math.random()*2;
    return score;
  }
  function computerTurn() {
    if(over)return;
    const moves=allMoves(board,"black");
    if(!moves.length){over=true;setStatus("You win — the computer has no legal moves.");return;}
    moves.sort((a,b)=>scoreMove(b)-scoreMove(a));
    const move=moves[0], at=apply(move);
    if(endCheck("red")){render();return;}
    if(move.captures.length&&!move.kinged) {
      let current=at;
      while(true) {
        const more=captureMoves(board,current.r,current.c,board[current.r][current.c]).map(m=>({...m,from:current}));
        if(!more.length)break;
        more.sort((a,b)=>scoreMove(b)-scoreMove(a));
        current=apply(more[0]);
      }
    }
    turn="red";selected=null;forcedFrom=null;legal=allMoves(board,"red");render();
    setStatus("Your turn — Red to move.");
  }
  function newGame() {
    board=initialBoard();selected=null;forcedFrom=null;turn="red";over=false;legal=allMoves(board,"red");
    render();setStatus("Your turn — Red moves first. Captures are compulsory.");
  }
  openButton.addEventListener("click",()=>{panel.hidden=false;newGame();panel.scrollIntoView({behavior:"smooth",block:"start"});});
  closeButton.addEventListener("click",()=>{panel.hidden=true;});
  resetButton.addEventListener("click",newGame);
  newGame();
}
