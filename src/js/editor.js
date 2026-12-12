// AppKit owns marked text, line wrapping and painting. This mirror gives refs
// synchronous edit ordering even when a mount is still waiting for the main
// thread. Positions, edits and selections use UTF-16 throughout.
import { editorUpdate } from "nsh:rt";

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
    return c >= 0xdc00 && c <= 0xdfff ? at-1 : at;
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
  return {get value() {return value;}, reset, patch, offset, position, clamp};
}

export function Editor(props) {
  const node = element("editor"), buffer = editorBuffer();
  const undo = [], redo = [];
  let selection = [[0,0]], disposed = false;
  const send = cmd => { if (!disposed) editorUpdate(node,cmd); };
  const writable = () => !disposed && !props.readOnly && !props.disabled;
  const primary = () => selection[selection.length-1];
  const selected = () => buffer.value.slice(Math.min(...primary()),Math.max(...primary()));
  const positions = () => selection.map(([a,h]) => ({anchor:buffer.position(a),head:buffer.position(h)}));
  const lineHeight = () => props.lineHeight || Math.ceil((props.fontSize || 14)*1.5);
  const natural = signal(0);
  const style = () => props.style ?? {};
  const pad = axis => Math.max(0, style()["padding"+axis] ?? style().padding ?? 4);

  function publishSelection() {
    props.onSelectionChange?.({selections:positions()});
  }
  function select(next, native = false) {
    if (disposed || !next.length) return;
    const ranges = next.map(([a,b]) => [buffer.clamp(a),buffer.clamp(b)]);
    const changed = selection.length !== ranges.length ||
      ranges.some(([a,b],i) => selection[i][0] !== a || selection[i][1] !== b);
    selection = ranges;
    if (!native) send({selection});
    if (changed) publishSelection();
  }

  // Input ranges refer to the same pre-edit document. Ignore overlaps,
  // compute the inverse in the new coordinate space, then patch back to front.
  function edit(input, after, native = false, record = true) {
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
    function moved(at) {
      let delta = 0;
      for (const [a,b,str] of edits) {
        if (at < a) break;
        if (at <= b) return a+delta+str.length;
        delta += str.length-(b-a);
      }
      return at+delta;
    }
    const next = after ?? selection.map(([a,b]) => [moved(a),moved(b)]);
    const previous = buffer.value;
    buffer.patch(edits);
    const changed = previous !== buffer.value;
    if (record && changed) {
      undo.push({edits,inverse,before:selection,after:next});
      if (undo.length > 500) undo.shift();
      redo.length = 0;
    }
    selection = next;
    if (!native) send({patch:edits.slice().reverse(),selection});
    if (changed) props.onChange?.({value:buffer.value});
    publishSelection();
  }
  function insertText(value) {
    const text = editorText(value);
    edit(selection.map(([a,b]) => [Math.min(a,b), Math.max(a,b), text]));
  }
  function setValue(value) {
    const next = editorText(value);
    if (disposed || next === buffer.value) return;
    undo.length = redo.length = 0;
    buffer.reset(next);
    send(next);
    select(selection);
  }
  function run(command) {
    if (disposed) return;
    switch (command) {
      case "selectAll": select([[0,buffer.value.length]]); break;
      case "findWithSelection": props.onFindWithSelection?.({query:selected()}); break;
      case "undo": case "redo": {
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
  function receive(raw) {
    if (disposed) return;
    const event = JSON.parse(raw);
    if (event.command) run(event.command);
    else if (event.edit) edit([event.edit],event.selection,true);
    else if (event.selection) select(event.selection,true);
  }

  for (const k of ["testID","accessibilityLabel","disabled","onFocus","onBlur","onLayout","focusStyle","onContextMenu"])
    forward(node,props,k);
  forward(node,props,"class" in props ? "class" : "className");
  prop(node,"onInputChange",receive);
  bindProp(node,"style",() => {
    const rows = props.minRows || props.maxRows;
    const min = props.minRows || 1, max = Math.max(min, props.maxRows || Infinity);
    const height = Math.min(max*lineHeight(),Math.max(min*lineHeight(),natural())) + pad("Vertical")*2;
    return {...(rows ? {height} : style().height == null ? {flex:1} : {}),...style()};
  });
  effect(() => {
    const config = {
      size: props.fontSize || 14, lineHeight:lineHeight(), family:props.fontFamily || "",
      readOnly:!!props.readOnly, placeholder:props.placeholder || "", wrap:!!props.softWrap,
      padX:pad("Horizontal"), padY:pad("Vertical"), color:style().color ?? props.styles?.content?.color
    };
    send({config});
  });
  buffer.reset(editorText(props.value ?? props.defaultValue));
  send(buffer.value);
  if ("value" in props) effect(() => setValue(props.value));
  if (props.autoFocus) send({focus:true});
  cleanup(() => { disposed = true; undo.length = redo.length = 0; });

  const methods = {
    value:async () => buffer.value, setValue, insert:insertText, run,
    edit:edits => edit(edits.map(e => [buffer.offset(e.range.start),buffer.offset(e.range.end),editorText(e.text)])),
    selectedText:async () => selected(), selections:async () => positions(),
    setSelections:ranges => select(ranges.map(s => [buffer.offset(s.anchor),buffer.offset(s.head)])),
    offsetToPosition:async at => buffer.position(at), positionToOffset:async pos => buffer.offset(pos),
    canUndo:async () => !!undo.length, canRedo:async () => !!redo.length,
    focus:() => send({focus:true})
  };
  if (props.ref) {
    const target = props.ref;
    let published;
    prop(node,"ref",ref => {
      if (ref) published = Object.assign(ref,methods);
      if (target.set) {
        if (ref || target.peek() === published) target.set(ref ?? null);
      } else target(ref);
    });
  }
  return node;
}
