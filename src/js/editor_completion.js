// Rank the tightest subsequence like nsh. ASCII strings can use the engine's
// native indexOf directly. For other labels retain Unicode scalar boundaries,
// including lowercase mappings that expand to multiple code points.
function completionTarget(text,lower) {
  if (!/[^\x00-\x7f]/.test(text.slice(0,256))) {
    const raw = text.slice(0,256);
    return {raw,fold:lower?.slice(0,256) ?? raw.toLowerCase()};
  }
  const raw = [], fold = [];
  for (const ch of text) {
    raw.push(ch);
    fold.push(ch.toLowerCase());
    if (raw.length === 256) break;
  }
  return {raw,fold};
}
function completionScore(entry,query) {
  const target = entry.item.filterText ?? entry.item.label;
  if (!entry.target) entry.target = completionTarget(target,target === entry.key ? entry.lower : undefined);
  const {raw,fold} = entry.target;
  const q = query.fold, n = q.length;
  if (n > fold.length) return Infinity;
  if (typeof raw === "string" && typeof query.raw === "string" && raw.startsWith(query.raw)) return 0;
  let best = Infinity, gap = Infinity;
  for (let i = fold.indexOf(q[0]); i >= 0; i = fold.indexOf(q[0],i+1)) {
    let j = i, misses = +(raw[i] !== query.raw[0]);
    for (let k = 1; k < n; ++k) {
      j = fold.indexOf(q[k],j+1);
      if (j < 0) return best;
      if (raw[j] !== query.raw[k]) ++misses;
    }
    if (j-i+1-n < gap) {
      gap = j-i+1-n;
      best = (gap*257+i)*257+misses;
      if (!gap) break;
    }
  }
  return best;
}
function compareCompletions(a,b) {
  return a.score-b.score || (a.lower < b.lower ? -1 : a.lower > b.lower ? 1 :
    a.key < b.key ? -1 : a.key > b.key ? 1 : a.index-b.index);
}

function editorCompletion(props,buffer,send,writable,carets,edit) {
  let session, timer, inline, requestId = 0, inlineId = 0, revision = 0;
  const primary = () => carets().at(-1);
  const enabled = () => props.completion && writable() && primary()[0] === primary()[1];
  const word = /^[\p{L}\p{N}_]$/u;
  const at = offset => String.fromCodePoint(buffer.value.codePointAt(offset) ?? 0);
  function wordStart(offset) {
    while (offset) {
      const prev = buffer.clamp(offset-1);
      if (!word.test(at(prev))) break;
      offset = prev;
    }
    return offset;
  }
  function hideInlineCompletion() {
    clearTimeout(timer);
    timer = undefined;
    if (inline?.text) send({ghost:""});
    inline = undefined;
  }
  function hideCompletions() {
    if (session?.visible) send({menu:false});
    session = undefined;
  }
  function close() { hideCompletions(); hideInlineCompletion(); }
  function paint() {
    const s = session;
    if (!s.hits.length) {
      if (s.visible) send({menu:false});
      s.visible = false;
      return;
    }
    hideInlineCompletion();
    s.visible = true;
    s.top = Math.max(s.selected-9,Math.min(s.top,s.selected));
    const rows = s.hits.slice(s.top,s.top+10).map(({item}) => [item.label,item.kind ?? "",item.detail ?? ""]);
    send({menu:{rows,index:s.selected-s.top,revision:++revision,
      documentation:s.hits[s.selected].item.documentation ?? ""}});
  }
  function refine() {
    const s = session;
    if (!s?.items) return;
    const text = buffer.value.slice(s.start,primary()[1]);
    const query = text && completionTarget(text);
    // Extending a subsequence can only discard matches. For deletion, edits
    // earlier in the word and a new provider answer, start with the full set.
    const candidates = s.hits && text.startsWith(s.query) ? s.hits : s.items;
    const hits = [];
    let sorted = true, last;
    for (const entry of candidates) {
      entry.score = query ? completionScore(entry,query) : 0;
      if (entry.score === Infinity) continue;
      if (sorted && last && compareCompletions(last,entry) > 0) sorted = false;
      hits.push(entry);
      last = entry;
    }
    if (!sorted) hits.sort(compareCompletions);
    s.query = text;
    s.hits = hits;
    s.top = s.selected = 0;
    paint();
  }
  function request(start,trigger,character) {
    hideCompletions();
    const offset = primary()[1], id = ++requestId;
    session = {start,trigger,id};
    props.onCompletionRequest?.({id,offset,position:buffer.position(offset),queryStart:start,
      query:buffer.value.slice(start,offset),trigger,...(character ? {character} : {})});
  }
  function presentCompletions(id,items,incomplete=false) {
    if (!session || session.id !== id || !enabled()) return;
    if (!items.length) return hideCompletions();
    session.hits = undefined;
    session.items = items.map((item,index) => {
      const key = item.sortText ?? item.label;
      return {item,index,key,lower:key.toLowerCase(),score:0,target:null};
    });
    session.incomplete = incomplete;
    refine();
  }
  function showCompletions() {
    if (!enabled()) return;
    hideInlineCompletion();
    request(wordStart(primary()[1]),"invoked");
  }
  function presentInlineCompletion(id,text) {
    if (inline?.id !== id || !enabled() || session?.visible) return;
    inline.text = editorText(text);
    send({ghost:inline.text});
  }
  function update(edits,typing) {
    hideInlineCompletion();
    if (!enabled()) return hideCompletions();
    const offset = primary()[1];
    if (typing && props.onInlineCompletionRequest) {
      timer = setTimeout(() => {
        if (!enabled() || session?.visible) return;
        inline = {id:++inlineId};
        props.onInlineCompletionRequest?.({id:inline.id,offset,position:buffer.position(offset)});
      },Math.max(0,props.inlineCompletionDelay ?? 300));
    }
    if (typing) {
      const ch = props.completionTriggerCharacters?.find(c => c && buffer.value.endsWith(c,offset));
      if (ch) return request(offset,"character",ch);
    }
    const s = session;
    if (!s && !typing) return;
    const start = wordStart(offset);
    if (s && start <= s.start && s.start <= offset && (!edits || edits.every(([a]) => a >= s.start)) &&
        !(edits && offset === s.start && s.trigger === "typing")) {
      if (edits && s.incomplete) return request(s.start,s.trigger);
      return refine();
    }
    hideCompletions();
    if (typing && start < offset && !word.test(at(offset))) request(start,"typing");
  }
  function accept(item) {
    const caret = primary()[1];
    let a = session.start, b = caret;
    if (item.range) {
      a = buffer.offset(item.range.start);
      b = buffer.offset(item.range.end);
      if (a > b) [a,b] = [b,a];
    }
    const text = editorText(item.insertText ?? item.label);
    const changes = [[a,b,text]];
    const prefix = buffer.value.slice(a,caret);
    for (const [anchor,head] of carets().slice(0,-1)) {
      if (anchor !== head || a > caret) continue;
      const x = head-prefix.length, y = head+Math.max(0,b-caret);
      if (x < 0 || y > buffer.value.length || buffer.clamp(y) !== y ||
          buffer.value.slice(x,head) !== prefix || buffer.value.slice(x,y).includes("\n") ||
          !(y <= a || x >= b)) continue;
      changes.push([x,y,text]);
    }
    close();
    edit(changes);
    props.onCompletionAccept?.({item});
  }
  function key(event) {
    if (!enabled()) return close();
    const k = event.key;
    if (k === "escape") return close();
    const s = session;
    if (!s?.visible) {
      if (k === "tab" && inline?.text) {
        const text = inline.text, pos = primary()[1];
        close();
        edit([[pos,pos,text]]);
      }
      return;
    }
    const count = s.hits.length;
    if (k === "click") {
      if (event.revision !== revision || !s.hits[s.top+event.index]) return;
      return accept(s.hits[s.top+event.index].item);
    }
    if (k === "enter" || k === "tab") return accept(s.hits[s.selected].item);
    if (k === "down" || k === "up") s.selected = (s.selected+(k === "up" ? -1 : 1)+count)%count;
    else s.selected = Math.max(0,Math.min(count-1,s.selected+(k === "pageUp" ? -9 : 9)));
    paint();
  }
  return {close,update,key,methods:{showCompletions,hideCompletions,presentCompletions,
    presentInlineCompletion,hideInlineCompletion}};
}
