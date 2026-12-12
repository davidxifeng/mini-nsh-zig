// Match nsh's fold_set ordering. Only outermost folds affect layout. A
// nested fold survives opening its parent. All line coordinates are 0-based.
function editorFolds(props,buffer,send,selections,select) {
  let folded = [], outer = [], provided, enabled, tab, cached;
  // Only whole-file commands populate this cache. Reuse the immutable
  // normalized array itself as an identity check on repeated foldAll.
  function allRanges() {
    if (provided) return provided;
    return cached ??= candidates();
  }
  const snapshot = () => folded.map(r => ({...r}));
  function normalize(input) {
    const sorted = input.map(({startLine,endLine}) => ({
      startLine:Math.trunc(startLine),endLine:Math.min(buffer.lines.length-1,Math.trunc(endLine))
    })).filter(r => r.startLine >= 0 && r.startLine < r.endLine)
      .sort((a,b) => a.startLine-b.startLine || b.endLine-a.endLine);
    const stack = [];
    return sorted.filter((r,i) => {
      if (i && sorted[i-1].startLine === r.startLine) return false;
      while (stack.length && stack.at(-1) < r.startLine) stack.pop();
      if (stack.length && r.endLine > stack.at(-1)) return false;
      stack.push(r.endLine);
      return true;
    });
  }
  function hide(r,line) { return r.startLine < line && line <= r.endLine; }
  function within(r,outer) { return r.startLine >= outer.startLine && r.endLine <= outer.endLine; }
  // The visible fold headers are disjoint. Most caret moves need only
  // one binary search and never touch the list of nested ranges.
  function hiding(line) {
    let lo = 0, hi = outer.length;
    while (lo < hi) {
      const mid = (lo+hi) >>> 1;
      if (outer[mid].endLine < line) lo = mid+1;
      else hi = mid;
    }
    return lo < outer.length && outer[lo].startLine < line ? outer[lo] : null;
  }
  function sync(next,move=false) {
    if (next === folded) return;
    if (next.length === folded.length && next.every((r,i) =>
        r.startLine === folded[i].startLine && r.endLine === folded[i].endLine)) return;
    folded = next;
    outer = [];
    for (const r of next) if (!outer.length || r.startLine > outer.at(-1).endLine) outer.push(r);
    send({folds:outer.map(r => [r.startLine,r.endLine])});
    if (move && outer.length) {
      let changed = false;
      const adjusted = selections().map(([a,h]) => {
        const r = hiding(buffer.row(h)) || hiding(buffer.row(a));
        if (!r) return [a,h];
        changed = true;
        const end = buffer.lines[r.startLine+1]-1;
        return [end,end];
      });
      if (changed) select(adjusted);
    }
    if (props.onFoldChange) props.onFoldChange({folds:snapshot()});
  }
  function markers() {
    send({foldStarts:provided ? provided.map(r => r.startLine) : null});
  }
  function configure(on,size) {
    if (!on || tab !== size) cached = undefined;
    enabled = on;
    tab = size;
    if (!on) sync([]);
  }
  function provide(ranges) {
    cached = undefined;
    const custom = provided !== undefined;
    provided = ranges == null ? undefined : normalize(ranges);
    if (custom || provided) markers();
  }
  function indent(line) {
    if (line < 0 || line >= buffer.lines.length) return -1;
    let depth = 0;
    for (let i = buffer.lines[line]; i < buffer.value.length; i++) {
      const c = buffer.value.charCodeAt(i);
      if (c === 32) depth++;
      else if (c === 9) depth += tab-depth%tab;
      else return c === 10 ? -1 : depth;
    }
    return -1;
  }
  // Local fold/toggle walks only the block and its enclosing indentation.
  function block(line) {
    const depth = indent(line);
    if (depth < 0) return;
    let endLine = line;
    for (let i = line+1; i < buffer.lines.length; ++i) {
      const n = indent(i);
      if (n < 0) continue;
      if (n <= depth) break;
      endLine = i;
    }
    if (line < endLine) return {startLine:line,endLine};
  }
  function enclosing(line) {
    if (provided) {
      let result;
      for (const r of provided) {
        if (r.startLine > line) break;
        if (line <= r.endLine) result = r;
      }
      return result;
    }
    const own = block(line);
    if (own) return own;
    let at = line;
    while (at < buffer.lines.length && indent(at) < 0) ++at;
    const depth = indent(at);
    if (depth <= 0) return;
    for (let i = line-1; i >= 0; --i) {
      const n = indent(i);
      if (n >= 0 && n < depth) return block(i);
    }
  }
  function candidates(outer) {
    if (provided) return outer ? provided.filter(r => within(r,outer)) : provided;
    const open = [], ranges = [];
    let last;
    for (let i = outer?.startLine ?? 0; i <= (outer?.endLine ?? buffer.lines.length-1); i++) {
      const n = indent(i);
      if (n < 0) continue;
      while (open.length && open.at(-1).depth >= n) open.pop().range.endLine = last.line;
      if (last && last.depth < n) {
        const range = {startLine:last.line,endLine:i};
        ranges.push(range);
        open.push({range,depth:last.depth});
      }
      last = {line:i,depth:n};
    }
    for (const entry of open) entry.range.endLine = last.line;
    return ranges;
  }
  function add(ranges) {
    if (!enabled || !ranges.length) return;
    // Check crossings at each edge of an incoming interval. Walk both
    // sorted streams together instead of comparing disjoint blocks.
    const open = [], allowed = [];
    let i = 0;
    for (const a of ranges.slice().sort((x,y) => x.startLine-y.startLine)) {
      while (i < folded.length && folded[i].startLine < a.startLine) {
        const b = folded[i++];
        while (open.length && open.at(-1) < b.startLine) open.pop();
        open.push(b.endLine);
      }
      while (open.length && open.at(-1) < a.startLine) open.pop();
      if (open.length && open.at(-1) < a.endLine) continue;
      let j = i;
      while (j < folded.length && folded[j].startLine <= a.endLine &&
          (folded[j].startLine === a.startLine || folded[j].endLine <= a.endLine)) j++;
      if (j === folded.length || folded[j].startLine > a.endLine) allowed.push(a);
    }
    sync(normalize(folded.concat(allowed)),true);
  }
  function reveal(offsets) {
    if (!folded.length) return;
    const lines = offsets.map(buffer.row);
    if (lines.some(hiding)) sync(folded.filter(r => !lines.some(line => hide(r,line))));
  }
  function action(line,close,recursive=false) {
    if (!enabled || !Number.isInteger(line) || line < 0 || line >= buffer.lines.length) return;
    const exists = folded.find(r => r.startLine === line);
    if (close ?? !exists) {
      if (exists && !recursive) return;
      const r = enclosing(line);
      if (r) add(recursive ? candidates(r) : [r]);
    } else {
      const r = exists || (recursive && enclosing(line));
      sync(folded.filter(f => r ? !(recursive ? within(f,r) : f === r) : !hide(f,line)));
    }
  }
  function run(cmd) {
    if (!enabled) return;
    if (cmd === "foldAll") {
      const all = allRanges();
      if (folded === all) return;
      if (!folded.length) sync(all,true);
      else add(all);
    } else if (cmd === "unfoldAll") sync([]);
    else if (cmd === "foldSelection") add(selections().map(([a,b]) => {
      const end = Math.max(a,b), last = buffer.row(end);
      return {startLine:buffer.row(Math.min(a,b)),endLine:last-Number(buffer.lines[last] === end)};
    }));
    else action(buffer.row(selections().at(-1)[1]),cmd.startsWith("fold"),cmd.endsWith("Recursive"));
  }
  // Carry provider ranges through patches until their next refresh. An edit
  // touching a collapsed block opens it. Later blocks move with their text.
  function beforeEdit(edits) {
    cached = undefined;
    if (!folded.length && !provided?.length) return;
    let next = folded;
    for (let i = edits.length-1; i >= 0; --i) {
      const [a,b,text] = edits[i], first = buffer.row(a), last = buffer.row(b);
      let end = first;
      for (let at = text.indexOf("\n"); at >= 0; at = text.indexOf("\n",at+1)) end++;
      const shift = n => n < first ? n : n > last ? n+end-last : Math.min(n,end);
      const carry = r => ({startLine:shift(r.startLine),endLine:shift(r.endLine)});
      next = next.filter(r => r.endLine < first || r.startLine > last).map(carry);
      if (provided) provided = provided.map(carry);
    }
    return () => {
      if (provided) { provided = normalize(provided); markers(); }
      sync(next);
    };
  }
  const methods = {
    fold:line => action(line,true), unfold:line => action(line,false),
    foldRecursive:line => action(line,true,true), unfoldRecursive:line => action(line,false,true),
    foldRange:range => add([range]), folds:async () => snapshot(),
    setFolds:ranges => { if (enabled) sync(normalize(ranges),true); },
    foldLevel:level => {
      if (!enabled || level < 1) return;
      const stack = [];
      add(allRanges().filter(r => {
        while (stack.length && stack.at(-1) < r.startLine) stack.pop();
        stack.push(r.endLine);
        return stack.length === level;
      }));
    }
  };
  return {methods,configure,provide,run,beforeEdit,reveal,get active() {return folded.length > 0;},toggle:line => action(line)};
}
