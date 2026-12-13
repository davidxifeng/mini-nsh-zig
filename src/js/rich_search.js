// Keep the query and UTF-16 hits on the session, never on a view. The
// editor regex bridge caches the most recent compiled pattern per thread.
export const search = options => richPlugin("search",options);
export const setSearchState = (query,range) => ({type:"searchState",query,range});
export const findNext = () => ({type:"searchFind"});
export const findNextNoWrap = () => ({type:"searchFind",noWrap:true});
export const findPrev = () => ({type:"searchFind",back:true});
export const findPrevNoWrap = () => ({type:"searchFind",back:true,noWrap:true});
export const replaceNext = () => ({type:"searchReplace"});
export const replaceNextNoWrap = () => ({type:"searchReplace",noWrap:true});
export const replaceCurrent = () => ({type:"searchReplace",current:true});
export const replaceAll = () => ({type:"searchReplace",all:true});

function richSearchState(query={},range) {
  return {query:{search:"",replace:"",caseSensitive:false,regexp:false,literal:false,wholeWord:false,...query},
    range:range ? {...range} : null};
}
function richMatches(session) {
  const state = session.searchState;
  if (!state?.query.search) return [];
  if (session.searchCache?.doc === session._doc && session.searchCache.state === state) return session.searchCache.hits;
  const {query:q,range} = state;
  const decode = s => q.literal ? s : s.replace(/\\([nrt\\])/g,(_,c)=>({n:"\n",r:"\r",t:"\t"}[c] ?? c));
  const pattern = q.regexp ? q.search : decode(q.search);
  const flags = +q.regexp + 2*q.caseSensitive + 4*q.wholeWord;
  const replace = decode(q.replace);
  const template = q.regexp ? replace.replace(/\$(\$|&|\d{1,2})/g,(_,g)=>g === "$" ? "$$" : "$"+"{"+(g === "&" ? 0 : g)+"}") : undefined;
  const hits = [];
  for (const row of session.index.rows) {
    if (range && row.from >= range.to) break;
    if (!row.text || row.atom || range && row.to <= range.from) continue;
    const matches = editorSearch(row.text,pattern,flags,template);
    if (matches.error) break;
    for (const [a,b,value] of matches) {
      const from = row.from+a, to = row.from+b;
      if (from === to || range && (from < range.from || to > range.to)) continue;
      hits.push({row,from,to,value:value ?? replace});
    }
  }
  session.searchCache = {state,doc:session._doc,hits};
  return hits;
}
function richSearchCommand(session,cmd,commit) {
  const hits = richMatches(session);
  if (!hits.length) return false;
  const {from,to} = session.selection;
  const match = hits.find(h=>h.from === from && h.to === to);
  const next = cmd.back ?
    hits.findLast(h=>h.to <= from) ?? (!cmd.noWrap && hits.findLast(h=>h.from >= to)) :
    hits.find(h=>h.from >= to) ?? (!cmd.noWrap && hits.find(h=>h.to <= from));
  if (cmd.type === "searchFind" || !match && !cmd.all)
    return !!next && !cmd.current && session.applyCommand(setTextSelection(next.from,next.to),commit);
  if (!commit) return true;
  const chosen = cmd.all ? hits : [match];
  const changes = new Map();
  let shift = 0, at, content;
  for (const hit of chosen) {
    const row = hit.row;
    if (!changes.has(row.node)) {
      content = [];
      at = row.from;
      changes.set(row.node,{...row.node,content});
    }
    richSlice(row,at,hit.from,content);
    richAppend(content,richTextNode(hit.value,richMarksAt(row,hit.from+1)));
    at = hit.to;
    shift += hit.value.length-(hit.to-hit.from);
  }
  for (let i=0; i<chosen.length; ++i) {
    const {row,to} = chosen[i];
    if (chosen[i+1]?.row !== row) richSlice(row,to,row.to,changes.get(row.node).content);
  }
  const map = pos => {
    let offset = 0;
    for (const h of chosen) {
      if (pos < h.from) break;
      if (pos < h.to) return h.from+offset+h.value.length;
      offset += h.value.length-(h.to-h.from);
    }
    return pos+offset;
  };
  const selection = cmd.all ? richSelection(map(session.selection.anchor),map(session.selection.head)) :
    !cmd.current && next ? richSelection(map(next.from),map(next.to)) : richSelection(from,to+shift);
  const {query,range} = session.searchState;
  return session.run({type:"document",doc:richRewrite(session._doc,changes),selection,
    searchState:range && richSearchState(query,{from:range.from,to:range.to+shift})});
}
