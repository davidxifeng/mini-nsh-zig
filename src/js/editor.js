// AppKit owns marked text, line wrapping and painting. This mirror gives refs
// synchronous edit ordering even when a mount is still waiting for the main
// thread. Positions, edits and selections use UTF-16 throughout.
import { computed as editorComputed, colorScheme } from "nsh";
import { child as editorChild, editorUpdate, editorSearch, editorStyle, tableWidth as editorWidth } from "nsh:rt";

function editorText(value) {
  return String(value ?? "").replace(/\r\n?/g,"\n");
}

function editorBuffer() {
  let value = "", lines = [0];
  function row(at) {
    let lo = 0, hi = lines.length;
    while (lo+1 < hi) {
      const mid = (lo+hi) >>> 1;
      if (lines[mid] > at) hi = mid;
      else lo = mid;
    }
    return lo;
  }
  function clamp(at) {
    at = Math.max(0, Math.min(value.length, Math.trunc(at) || 0));
    const c = value.charCodeAt(at);
    return at && c >= 0xdc00 && c <= 0xdfff ? at-1 : at;
  }
  function position(at) {
    at = clamp(at);
    const line = row(at);
    return {line,column:at-lines[line]};
  }
  function offset(pos) {
    const line = Math.max(0, Math.trunc(pos.line) || 0);
    if (line >= lines.length) return value.length;
    const end = line+1 < lines.length ? lines[line+1]-1 : value.length;
    return clamp(Math.min(end,lines[line]+Math.max(0,pos.column || 0)));
  }
  function reset(text) {
    value = text;
    lines = [0];
    for (let i = text.indexOf("\n"); i !== -1; i = text.indexOf("\n",i+1)) lines.push(i+1);
  }
  function patch(edits) {
    if (edits.length !== 1) {
      let start = 0, next = "";
      for (const [a,b,str] of edits) { next += value.slice(start,a)+str; start = b; }
      reset(next+value.slice(start));
      return;
    }
    const [a,b,str] = edits[0];
    const first = row(a)+1, after = row(b)+1, delta = str.length-(b-a);
    const newLines = [];
    for (let i = str.indexOf("\n"); i !== -1; i = str.indexOf("\n",i+1)) newLines.push(a+i+1);
    if (delta) for (let i = after; i < lines.length; ++i) lines[i] += delta;
    if (newLines.length || first !== after)
      lines = lines.slice(0,first).concat(newLines,lines.slice(after));
    value = value.slice(0,a)+str+value.slice(b);
  }
  return {get value() {return value;}, get lines() {return lines;}, row, reset, patch, offset, position, clamp};
}

export function Editor(props) {
  const node = element("editor"), buffer = editorBuffer();
  const adapter = props[richHost];
  const undo = [], redo = [];
  let editing;
  let selection = [[0,0]], disposed = false;
  const send = cmd => !disposed && editorUpdate(node,cmd);
  const pending = new Map();
  let nextRequest = 1;
  function measureEditor(read, args, fallback) {
    const id = nextRequest++;
    if (!send({id,read,...args})) return Promise.resolve(fallback);
    return new Promise(resolve => pending.set(id,{resolve,fallback}));
  }
  const folds = editorFolds(props,buffer,send,() => selection,select);
  const reveal = (pos,center=false) => {
    const at = buffer.offset(pos);
    folds.reveal([at]);
    send({reveal:at,center});
  };
  const lineStart = line => ({line,column:0});
  const writable = () => !disposed && !props.readOnly && !props.disabled;
  const primary = () => selection[selection.length-1];
  const selected = () => buffer.value.slice(Math.min(...primary()),Math.max(...primary()));
  const positions = () => selection.map(([a,h]) => ({anchor:buffer.position(a),head:buffer.position(h)}));
  const lineHeight = () => props.lineHeight || (props.fontSize ? Math.ceil(props.fontSize*1.5) : 20);
  const completion = "completion" in props ? editorCompletion(props,buffer,send,writable,() => selection,edit) : null;
  const natural = signal(0);
  const baseStyle = "class" in props || "className" in props || "classList" in props ?
    editorComputed(() => editorStyle(__nsh_classes(props))) : () => undefined;
  const style = () => flattenStyle(props.style) ?? {};
  const pad = axis => Math.max(0, style()["padding"+axis] ?? style().padding ?? baseStyle()?.["padding"+axis] ?? 0);

  let query = "", flags = 0, scope, matches = [], lastSearch;
  function lowerBound(at) {
    let lo = 0, hi = matches.length;
    while (lo < hi) {
      const mid = (lo+hi) >>> 1;
      if (matches[mid][0] < at) lo = mid+1;
      else hi = mid;
    }
    return lo;
  }
  function currentMatch() {
    const a = Math.min(...primary()), b = Math.max(...primary()), i = lowerBound(a);
    return i < matches.length && matches[i][0] === a && matches[i][1] === b ? i : null;
  }
  function reportSearch() {
    if (!("search" in props)) return;
    const result = {count:matches.length,current:currentMatch()};
    if (matches.error) result.error = matches.error;
    if (lastSearch && result.count === lastSearch.count && result.current === lastSearch.current &&
        result.error === lastSearch.error) return;
    lastSearch = result;
    props.onSearchChange?.({result});
  }
  function scan(replacement) {
    if (!query) return [];
    const found = editorSearch(buffer.value,query,flags,replacement);
    return scope && !found.error ? found.filter(([a,b]) => scope.some(([l,r]) => a >= l && b <= r)) : found;
  }
  function refreshSearch(previous,changes) {
    if (!query && !matches.length && !matches.error) { reportSearch(); return; }
    // For literal single-line queries, rescan only touched lines. A truncated
    // result, scope or multiline pattern needs the full document.
    if (changes?.length === 1 && !scope && !(flags&1) && !query.includes("\n") &&
        matches.length < 10000 && !matches.error) {
      const [a,b] = changes[0];
      const shift = buffer.value.length-previous.length;
      const start = a ? previous.lastIndexOf("\n",a-1)+1 : 0;
      const nl = previous.indexOf("\n",b);
      const end = nl === -1 ? previous.length : nl;
      const fresh = editorSearch(buffer.value.slice(start,end+shift),query,flags);
      const left = lowerBound(start), right = lowerBound(end+1);
      const before = matches.slice(0,left);
      const after = matches.slice(right);
      if (shift) for (const pair of after) { pair[0]+=shift; pair[1]+=shift; }
      matches = before.concat(fresh.map(([x,y]) => [x+start,y+start]),after).slice(0,10000);
    } else matches = scan();
    send({matches});
    reportSearch();
  }
  function search(spec) {
    const next = editorText(spec?.query);
    const options = (spec?.regex ? 1 : 0) | (spec?.caseSensitive ? 2 : 0) | (spec?.wholeWord ? 4 : 0);
    if (lastSearch && next === query && options === flags && !!scope === !!spec?.inSelection) return;
    if (spec?.inSelection) {
      if (!scope) scope = selection.map(([a,b]) => {
        if (a !== b) return [Math.min(a,b),Math.max(a,b)];
        const nl = buffer.value.indexOf("\n",a);
        return [a ? buffer.value.lastIndexOf("\n",a-1)+1 : 0,nl < 0 ? buffer.value.length : nl];
      });
    } else scope = undefined;
    query = next;
    flags = options;
    refreshSearch();
  }
  function find(forward,from) {
    if (!matches.length) return;
    const i = currentMatch();
    let target = lowerBound(from ?? Math.min(...primary()));
    if (!forward) --target;
    else if (from == null && i != null) ++target;
    const [a,b] = matches[(target+matches.length)%matches.length];
    select([[a,b]]);
  }
  function replaceMatches(value,all) {
    if (!writable() || !matches.length) return 0;
    const i = currentMatch();
    if (!all && i == null) { find(true); return 0; }
    const text = editorText(value);
    const found = flags&1 ? scan(text) : matches;
    const changes = (all ? found : [found[i]]).map(([a,b,t]) => [a,b,t ?? text]);
    const end = changes[0][0]+changes[0][2].length;
    edit(changes);
    if (!all) find(true,end);
    return changes.length;
  }
  async function clipboardAction(command) {
    if (command !== "copy" && !writable()) return;
    const before = buffer.value, ranges = selection;
    const valid = () => writable() && before === buffer.value && selection === ranges;
    try {
      if (command === "paste") {
        const text = await Clipboard.readText();
        if (text && valid()) adapter ? adapter.paste(text) : insertText(text);
      } else {
        const text = ranges.map(([a,b]) => before.slice(Math.min(a,b), Math.max(a,b))).join("\n");
        if (text && await Clipboard.writeText(text) === "written" && command === "cut" && valid()) insertText("");
      }
    } catch {
      // Denied or unavailable clipboard access must leave the document intact.
    }
  }

  function publishSelection() {
    if (adapter) adapter.select(...primary());
    reportSearch();
    props.onSelectionChange?.({selections:positions()});
  }
  function select(next, mode) {
    if (disposed || !next.length) return;
    const ranges = next.map(([a,b]) => [buffer.clamp(a),buffer.clamp(b)]);
    const changed = selection.length !== ranges.length ||
      ranges.some(([a,b],i) => selection[i][0] !== a || selection[i][1] !== b);
    selection = ranges;
    if (folds.active) folds.reveal(ranges.flat());
    if (mode !== "native") send(mode === "preserveScroll" ? {selection,preserveScroll:true} : {selection});
    if (changed) {
      completion?.update();
      publishSelection();
    }
  }

  // Input ranges refer to the same pre-edit document. Ignore overlaps,
  // compute the inverse in the new coordinate space, then patch back to front.
  function edit(input, after, native = false, record = true, pasting = false) {
    if (!writable() || !input.length) return;
    const edits = [], inverse = [];
    let end = -1, change = 0;
    for (const [a,b,str] of input.sort((x,y) => x[0]-y[0])) {
      if (a < end || a > b || b > buffer.value.length) continue;
      if (a === end && a === b && edits.at(-1)?.[0] === a) continue;
      const start = a+change;
      edits.push([a,b,str]);
      inverse.push([start,start+str.length,buffer.value.slice(a,b)]);
      end = b;
      change += str.length-(b-a);
    }
    if (!edits.length) return;
    function moved(at,left = false) {
      let delta = 0;
      for (const [a,b,str] of edits) {
        if (at < a || (left && at === a)) break;
        if (at <= b) return a+delta+str.length;
        delta += str.length-(b-a);
      }
      return at+delta;
    }
    const next = typeof after === "function" ? after(moved) : after ?? selection.map(([a,b]) => [moved(a),moved(b)]);
    const previous = buffer.value;
    if (pendingLink) hideDefinitionLink();
    if (scope) scope = scope.map(([a,b]) => [edits.some(e => e[0] === a) ? a : moved(a), moved(b)]);
    for (const d of diagnostics) {
      const empty = d.start === d.end;
      d.start = moved(d.start);
      d.end = empty ? d.start : Math.max(d.start,moved(d.end));
    }
    const carry = folds.beforeEdit(edits);
    const shiftBlocks=blocks?.carry(moved);
    buffer.patch(edits);
    const changed = previous !== buffer.value;
    if (record && changed && !adapter) {
      undo.push({edits,inverse,before:selection,after:next});
      if (undo.length > 500) undo.shift();
      redo.length = 0;
    }
    selection = next;
    if (!native) send({patch:edits.slice().reverse(),selection});
    carry?.();
    shiftBlocks?.();
    if (edgeMarks.length) {
      let shifted=false;
      for (const m of edgeMarks) {
        const a=moved(m.start), b=moved(m.end);
        if (a!==m.start || b!==m.end) {m.start=a;m.end=b;shifted=true;}
      }
      if (shifted) send({edgeMarks});
    }
    if (changed) {
      adapter?.edited(edits,pasting);
      props.onChange?.({value:buffer.value});
      if (query) refreshSearch(previous,edits);
    }
    publishSelection();
    if (changed && selection === next) completion?.update(edits,native && edits[0][2].length > 0);
  }
  function insertText(value) {
    const text = editorText(value);
    edit(selection.map(([a,b]) => [Math.min(a,b), Math.max(a,b), text]));
  }
  function setValue(value) {
    const next = editorText(value);
    if (disposed || next === buffer.value) return;
    if (pendingLink) hideDefinitionLink();
    undo.length = redo.length = 0;
    completion?.close();
    const carry = folds.beforeEdit([[0,buffer.value.length,next]]);
    buffer.reset(next);
    for (const d of diagnostics) {
      d.start = buffer.offset(d.item.range.start);
      d.end = buffer.offset(d.item.range.end);
    }
    send(next);
    carry?.();
    blocks?.reset();
    if (edgeMarks.length) {
      for (const m of edgeMarks) {
        m.start=buffer.offset(m.range.start);
        m.end=buffer.offset(m.range.end);
      }
      send({edgeMarks});
    }
    if (query) refreshSearch();
    select(selection);
  }
  let definitionId = 0, pendingLink = 0;
  function requestDefinition(trigger,offset,[a,b]) {
    if (!props.onDefinitionRequest) return;
    if (pendingLink && trigger !== "hover") hideDefinitionLink();
    const id = ++definitionId;
    pendingLink = trigger === "hover" ? id : 0;
    props.onDefinitionRequest({id,trigger,offset,position:buffer.position(offset),
      range:{start:buffer.position(a),end:buffer.position(b)}});
  }
  function hideDefinitionLink() {
    pendingLink = 0;
    send({link:null});
  }
  function definitionAtCaret() {
    const offset = primary()[1], text = buffer.value;
    const symbol = i => i >= 0 && i < text.length && /[\p{L}\p{N}_]/u.test(String.fromCodePoint(text.codePointAt(i)));
    let a = offset, b = offset;
    while (a && symbol(buffer.clamp(a-1))) a = buffer.clamp(a-1);
    while (symbol(b)) b += text.codePointAt(b) > 65535 ? 2 : 1;
    requestDefinition("key",offset,[a,b]);
  }
  async function codeActions() {
    if (!props.onCodeActionRequest) return;
    const [a,h] = primary();
    const range = {start:buffer.position(Math.min(a,h)),end:buffer.position(Math.max(a,h))};
    const position = buffer.position(h);
    const bounds = await measureEditor("caret",{at:h},null);
    if (!disposed) props.onCodeActionRequest?.({range,position,bounds});
  }
  function run(command) {
    if (disposed) return;
    switch (command) {
      case "indent": case "outdent": case "newline": case "newlineAbove": case "newlineBelow":
        if (writable()) {
          editorIndent(command,buffer,selection,editing,edit);
          send({reveal:primary()[1]});
        }
        break;
      case "goToDefinition": definitionAtCaret(); break;
      case "showCodeActions": void codeActions(); break;
      case "fold": case "unfold": case "foldAll": case "unfoldAll":
      case "foldRecursive": case "unfoldRecursive": case "foldSelection": folds.run(command); break;
      case "showCompletions": completion?.methods.showCompletions(); break;
      case "copy": case "cut": case "paste": void clipboardAction(command); break;
      case "findNext": case "findPrevious": find(command === "findNext"); break;
      case "selectAll": select([[0,buffer.value.length]]); break;
      case "findWithSelection": props.onFindWithSelection?.({query:selected()}); break;
      case "undo": case "redo": {
        if (adapter) return adapter.history(command);
        const reverse = command === "undo";
        const from = reverse ? undo : redo;
        if (!writable() || !from.length) return;
        const entry = from.pop();
        (reverse ? redo : undo).push(entry);
        edit(reverse ? entry.inverse : entry.edits, reverse ? entry.before : entry.after, false, false);
        break;
      }
      case "transformToUppercase": case "transformToLowercase": {
        const [a,b] = primary(), start = Math.min(a,b), stop = Math.max(a,b);
        const text = command === "transformToUppercase" ? selected().toUpperCase() : selected().toLowerCase();
        edit([[start,stop,text]],[[start,start+text.length]]);
        break;
      }
    }
  }
  let diagnostics = [];
  function pointer(hit,clicks) {
    const {offset,word,modifiers,pagePosition,pageBounds,after} = hit;
    const event = {offset,position:buffer.position(offset),modifiers,pagePosition,
      range:{start:buffer.position(word[0]),end:buffer.position(word[1])}};
    if (clicks) {
      props.onTextPress?.({...event,clicks});
      if (clicks === 1 && modifiers.platform && !modifiers.alt && /[\p{L}\p{N}_]/u.test(buffer.value.slice(...word)))
        requestDefinition("press",offset,word);
      return;
    }
    if (!props.onHover) return;
    const marks = [];
    for (const {start,end,item} of diagnostics) {
      const eol = start === buffer.value.length || buffer.value[start] === "\n";
      if (start === end ? start === (eol ? after : offset) : start <= offset && offset < end)
        marks.push({...item,range:{start:buffer.position(start),end:buffer.position(end)}});
    }
    props.onHover({...event,pageBounds,diagnostics:marks});
  }
  function receive(raw) {
    if (disposed) return;
    const event = JSON.parse(raw);
    if (event.reply) {
      const entry = pending.get(event.reply);
      pending.delete(event.reply);
      entry?.resolve(event.value);
    } else if (event.metrics) {
      const [x,y,w,h,cw,ch,rowsHeight] = event.metrics;
      if (props.minRows || props.maxRows) natural.set(rowsHeight);
      adapter?.geometry(event.fragments,x,y,w,event.page);
      if (event.blocks) blocks?.show(event.blocks,event.gutter,y,h);
      props.onScroll?.({zoomScale:1,offset:{x,y},size:{width:w,height:h},contentSize:{width:cw,height:ch}});
    } else if (event.command) run(event.command);
    else if (event.definition) requestDefinition("hover",event.definition.offset,event.definition.word);
    else if (event.cancelDefinition) pendingLink = 0;
    else if (event.context) {
      const {offset,x,y}=event.context;
      props.onContextMenu?.({position:buffer.position(offset),x,y});
    }
    else if (event.hover || event.press) pointer(event.hover ?? event.press,event.clicks);
    else if (event.leave) props.onHoverEnd?.();
    else if (event.lineNumber != null) props.onLineNumberPress?.({line:event.lineNumber});
    else if (event.toggleFold != null) folds.toggle(event.toggleFold);
    else if (event.key) completion?.key(event);
    else if (event.readonlyInput) adapter?.readonlyInput();
    else if (event.composing != null) adapter?.composing(event.composing);
    else if (event.edit) edit([event.edit],event.selection,true,true,event.pasting);
    else if (event.selection) select(event.selection,"native");
  }

  for (const k of ["testID","role","accessibilityState","accessibilityElementsHidden","accessibilityDescription","accessibilityHint","accessibilityDescribedBy","accessibilityLabel","disabled","onFocus","onBlur","onLayout","focusStyle","onMouseEnter","onMouseMove","onMouseLeave","onMouseUp"])
    forward(node,props,k);
  forwardClasses(node, props);
  prop(node,"onInputChange",receive);
  if (adapter) {
    prop(node,"onPaste",adapter.receivePaste);
    bindProp(node,"__onPasteFiles",()=>adapter.pasteFiles);
  }
  bindProp(node,"style",() => {
    const rows = props.minRows || props.maxRows;
    const min = props.minRows || 1, max = Math.max(min, props.maxRows || Infinity);
    const height = Math.min(max*lineHeight(),Math.max(min*lineHeight(),natural())) + pad("Vertical")*2;
    return {...("blocks" in props?{overflow:"hidden"}:{}),backgroundColor:props.styles?.content?.backgroundColor,...(rows ? {height} : style().height == null ? {flex:1} : {}),...style()};
  });
  let blocks, edgeMarks=[];
  buffer.reset(editorText(props.value ?? props.defaultValue));
  adapter?.attach({send,buffer,setValue,select,primary,measureEditor});
  effect(() => {
    if (completion && (!props.completion || props.readOnly || props.disabled)) completion.close();
    const parts = {};
    for (const k of ["gutter","lineNumber","activeLineNumber","activeLine","indentGuide","foldMarker","foldPlaceholder","definitionLink","whitespace","caret","overviewRuler"]) {
      const name = props.classes?.[k], style = props.styles?.[k];
      if (name || style) parts[k] = {...(name ? editorStyle(name) : null),...style};
    }
    const language = editorLanguageFor(props.language);
    const tab = Math.max(1,Math.min(256,Math.trunc(props.tabSize ?? language.tab) || 1));
    editing = {language,tab,hard:props.hardTabs ?? language.hard,autoIndent:props.autoIndent !== false};
    const size=props.fontSize || (adapter ? 14 : 13);
    const config = {
      context:!!props.onContextMenu,hover:!!(props.onHover || props.onHoverEnd),press:!!props.onTextPress,
      definitions:!!props.onDefinitionRequest,actions:!!props.onCodeActionRequest,
      pairs:language.rule !== "diff" && props.autoClose !== false,
      closerIndent:language.rule !== "diff" && editing.autoIndent,quotes:language.quotes,word:language.word,
      folding:props.folding !== false,
      whitespaces:!!props.showWhitespaces,
      numbers:props.lineNumbers !== false, guides:props.indentGuides !== false, highlightRow:props.activeLine !== false, parts, tab,
      hasBlocks:"blocks" in props,rich:!!adapter,autoCorrect:adapter?.autoCorrect,
      pasteMaxSize:adapter?.pasteMaxSize,pasteFiles:!!adapter?.pasteFiles,metrics:!!(props.minRows || props.maxRows || props.onScroll || "blocks" in props),
      digit:props.lineNumbers===false || props.fontFamily ? 0 : editorWidth("0".repeat(32),size,true)/32,
      strip:props.gutterDecorationsWidth??3,inset:props.scrollbarInset,
      size, lineHeight:lineHeight(), family:props.fontFamily || "",
      readOnly:!!props.readOnly, placeholder:props.placeholder || "", wrap:!!props.softWrap,
      padX:pad("Horizontal"), padY:pad("Vertical"), color:style().color ?? props.styles?.content?.color ?? baseStyle()?.color
    };
    send({config});
    folds.configure(config.folding,tab);
  });
  effect(() => {
    const beyond = props.minRows != null || props.maxRows != null ? false : props.scrollBeyondLastLine;
    const rows = n => Number.isInteger(n) && n >= 0 ? Math.min(0xffffffff,n) : -1;
    send({pastEnd:beyond === false ? 0 : rows(beyond),surrounding:rows(props.cursorSurroundingLines)});
  });
  send(buffer.value);
  if ("blocks" in props) blocks=editorBlocks(node,props,buffer,send);
  if ("value" in props) effect(() => setValue(props.value));
  if ("foldRanges" in props) effect(() => folds.provide(props.foldRanges));
  if ("search" in props) effect(() => search(props.search));
  if ("language" in props || "decorations" in props) effect(() => {
    send({syntax:{language:props.highlighting === false ? "" : props.language ?? "", dark:colorScheme() === "dark"}});
  });
  if ("diagnostics" in props || "decorations" in props) effect(() => {
    const classes = new Map();
    function resolve(name,style) {
      if (!name) return style ?? {};
      if (!classes.has(name)) classes.set(name,editorStyle(name));
      return style ? {...classes.get(name),...style} : classes.get(name);
    }
    const offsets = r => [buffer.offset(r.start),buffer.offset(r.end)];
    const annotations = [], edges=[];
    for (const d of props.decorations ?? []) {
      if (d.gutter || d.overviewRuler) {
        const [start,end]=offsets(d.range);
        const color=mark=>resolve(mark.class,mark.style).backgroundColor;
        edges.push({range:d.range,start,end,
          gutter:d.gutter && {before:d.gutter.placement==="before",color:color(d.gutter)},
          ruler:d.overviewRuler && {lane:d.overviewRuler.lane,color:color(d.overviewRuler)}});
      }
      // A range alone has no visual effect. Some apps insert one across
      // the document to force a cache refresh when switching palettes.
      if (!d.style && !d.class && !d.token && !d.fontFamily && !d.fontSize && !d.label) continue;
      const style = resolve(d.class,d.style);
      const run = {range:offsets(d.range),style};
      if (d.token) run.token = d.token;
      if (d.fontFamily) run.family = d.fontFamily;
      if (d.fontSize) run.size = d.fontSize;
      if (d.label) {
        run.label = d.label;
        run.box = resolve(d.labelClass,d.labelStyle);
      }
      annotations.push(run);
    }
    diagnostics = [];
    for (const d of props.diagnostics ?? []) {
      const [start,end] = offsets(d.range);
      diagnostics.push({start,end,item:d});
      const tags = d.tags ?? [];
      const unnecessary = tags.includes("unnecessary"), deprecated = tags.includes("deprecated");
      const style = unnecessary ? props.styles?.unnecessaryText : deprecated ? props.styles?.deprecatedText : null;
      annotations.push({range:[start,end],severity:d.severity ?? "error",unnecessary,deprecated,
        message:[d.source,d.code,d.message].filter(Boolean).join(" · "),style:style ?? {}});
    }
    if (edgeMarks.length || edges.length) send({edgeMarks:edges});
    edgeMarks=edges;
    send({annotations});
  });
  if (props.autoFocus) send({focus:true});
  cleanup(() => {
    disposed = true;
    completion?.close();
    undo.length = redo.length = 0;
    for (const {resolve,fallback} of pending.values()) resolve(fallback);
    pending.clear();
  });

  const methods = {
    ...folds.methods,
    hideDefinitionLink,
    presentDefinitionLink(id,range) {
      if (!pendingLink || id !== pendingLink) return;
      const a = buffer.offset(range.start), b = buffer.offset(range.end);
      if (a !== b) send({link:[Math.min(a,b),Math.max(a,b)]});
    },
    ...(completion?.methods ?? {
      showCompletions() {}, hideCompletions() {}, presentCompletions() {},
      hideInlineCompletion() {}, presentInlineCompletion() {}
    }),
    replace:value => { replaceMatches(value,false); },
    replaceAll:async value => ({count:replaceMatches(value,true)}),
    value:async () => buffer.value, setValue, insert:insertText, run,
    edit:edits => edit(edits.map(e => [buffer.offset(e.range.start),buffer.offset(e.range.end),editorText(e.text)])),
    selectedText:async () => selected(), selections:async () => positions(),
    setSelections:ranges => select(ranges.map(s => [buffer.offset(s.anchor),buffer.offset(s.head)])),
    offsetToPosition:async at => buffer.position(at), positionToOffset:async pos => buffer.offset(pos),
    canUndo:async () => !!undo.length, canRedo:async () => !!redo.length,
    scrollOffset:() => measureEditor("offset",{},{x:0,y:0}),
    setScrollOffset:p => send({scroll:[Number.isFinite(p.x) ? p.x : 0,Number.isFinite(p.y) ? p.y : 0]}),
    scrollToLine:line => reveal(lineStart(line)),
    revealPosition:reveal,
    goToLine:line => {
      const at = buffer.offset(lineStart(line));
      select([[at,at]]);
      send({reveal:at,center:true});
    },
    caretBounds:() => measureEditor("caret",{at:primary()[1]},null),
    rangeBounds:range => measureEditor("range",{range:[buffer.offset(range.start),buffer.offset(range.end)]},[]),
    visibleRange:async () => {
      const [a,b] = await measureEditor("visible",{},[0,0]);
      return {start:buffer.position(a),end:buffer.position(b)};
    }
  };
  if (props.ref) {
    const target = props.ref;
    prop(node,"ref",ref => {
      publishRef(target,Object.assign(ref,methods));
      // Editor sessions currently use their own detach notification in mymd.
      if (!target.set) cleanup(()=>target(null));
    });
  }
  return node;
}

// Blocks stay attached to the start (above) or end (below) of the logical
// line. Geometry is native, while renderBlock and its lifetime stay in JS.
function editorBlocks(node,props,buffer,send) {
  let items=[],groups=new Map(),viewport,lastRows;
  const visible=signal([]);
  function publish() {
    groups=new Map();
    for (const item of items) {
      const {line,height,above}=item;
      let g=groups.get(line);
      if (!g) groups.set(line,g={before:[],after:[],a:0,b:0});
      if (above) {g.before.push(item);g.a+=height;}
      else {g.after.push(item);g.b+=height;}
    }
    const rows=Array.from(groups,([line,g])=>[line,g.a,g.b]).sort((a,b)=>a[0]-b[0]);
    if (lastRows && rows.length===lastRows.length && rows.every((r,i)=>r.every((v,k)=>v===lastRows[i][k]))) {
      if (viewport) show(...viewport);
    } else {
      lastRows=rows;
      viewport=null;
      send({blocks:rows});
    }
  }
  function reset() {
    items=[];
    for (const b of props.blocks??[]) {
      const line=Math.min(buffer.lines.length-1,Math.max(0,Math.trunc(b.line)||0));
      if (Number.isFinite(b.height) && b.height>0)
        items.push({id:String(b.id),line,height:b.height,above:b.placement==="above"});
    }
    publish();
  }
  effect(reset);
  each(node,()=>props.renderBlock?visible():[],v=>v.id,current=>{
    const view=createView();
    bindProp(view,"style",()=>{
      const v=current();
      return {position:"absolute",left:v.left,right:0,top:v.top,height:v.height,overflow:"hidden"};
    });
    const content=computed(()=>current().height+"/"+current().placement);
    editorChild(view,()=>{
      content();
      const {id,line,height,placement}=untracked(current);
      return props.renderBlock?.({id,line,height,placement});
    },true);
    return view;
  },true);
  return {
    reset,
    carry(moved) {
      const changes=items.map(b=>{
        const offset=b.above?buffer.lines[b.line]:(buffer.lines[b.line+1]??(buffer.value.length+1))-1;
        return moved(offset,!b.above);
      });
      return ()=>{
        let changed=false;
        for (let i=0;i<items.length;i++) {
          const line=buffer.row(changes[i]);
          if (line!==items[i].line) {items[i].line=line;changed=true;}
        }
        if (changed) publish();
      };
    },
    show
  };
  function show(boxes,left,y,h) {
    viewport=[boxes,left,y,h];
    const next=[],ids=new Set();
    for (const [line,above,start] of boxes) {
      const group=groups.get(line);
      if (!group) continue;
      let top=start-y;
      for (const item of above?group.before:group.after) {
        const {height,id}=item;
        if (top<h && top+height>0 && !ids.has(id)) {
          ids.add(id);
          next.push({line,id,left,top,height,placement:above?"above":"below"});
        }
        top+=height;
      }
    }
    visible.set(next);
  }
}
