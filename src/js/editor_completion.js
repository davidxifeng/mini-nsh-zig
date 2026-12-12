// Rank the tightest subsequence like nsh. Bound work on long labels and keep
// provider objects (including replacement ranges) out of the AppKit bridge.
function completionScore(target, query) {
  if (!query.length) return 0;
  let best = Infinity, gap = Infinity;
  for (let i = 0; i < target.length; i++) {
    if (target[i].toLowerCase() !== query[0].toLowerCase()) continue;
    let j = i, misses = 0;
    for (const ch of query) {
      const lower = ch.toLowerCase();
      while (j < target.length && target[j].toLowerCase() !== lower) ++j;
      if (j === target.length) return best;
      if (target[j++] !== ch) ++misses;
    }
    if (j-i-query.length < gap) {
      gap = j-i-query.length;
      best = (gap*257+i)*257+misses;
      if (!gap) break;
    }
  }
  return best;
}
function completionChars(text) {
  const chars = [];
  for (const char of text) {
    chars.push(char);
    if (chars.length === 256) break;
  }
  return chars;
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
    const query = completionChars(buffer.value.slice(s.start,primary()[1]));
    s.hits = [];
    for (const entry of s.items) {
      if (query.length && !entry.target) entry.target = completionChars(entry.item.filterText ?? entry.item.label);
      entry.score = completionScore(entry.target,query);
      if (Number.isFinite(entry.score)) s.hits.push(entry);
    }
    s.hits.sort((a,b) => a.score-b.score || (a.lower < b.lower ? -1 : a.lower > b.lower ? 1 :
      a.key < b.key ? -1 : a.key > b.key ? 1 : 0));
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
    session.items = items.map(item => {
      const key = item.sortText ?? item.label;
      return {item,key,lower:key.toLowerCase()};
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
