// ProseMirror positions count UTF-16 text units, one position for a leaf,
// and an opening and closing position for each container except the doc.
// Use the same GFM parser and JS values as TextView. Keep formatting out
// of the backing string so a selection can cross inline mark boundaries.
const richContainer = (type,content,attrs) => ({type,...(attrs ? {attrs} : {}),...(content.length ? {content} : {})});
const richTextNode = (text,marks) => ({type:"text",text,...(marks?.length ? {marks} : {})});
function richAppend(out,node) {
  if (node.type === "text") {
    if (!node.text) return;
    const prev = out.at(-1);
    if (prev?.type === "text" && (prev.marks === node.marks || JSON.stringify(prev.marks) === JSON.stringify(node.marks))) {
      out[out.length-1] = {...prev,text:prev.text+node.text};
      return;
    }
  }
  out.push(node);
}
function richInlines(nodes,marks=[],out=[]) {
  for (const n of nodes ?? []) {
    const type = {strong:"bold",emphasis:"italic",strikethrough:"strike",code:"code",link:"link"}[n.type];
    const next = type ? [...marks,type === "link" ? {type,attrs:{href:n.url,title:n.title ?? null}} : {type}] : marks;
    if (n.content) richInlines(n.content,next,out);
    else if (n.type === "break") richAppend(out,{type:"hardBreak"});
    else if (n.type === "image") richAppend(out,{type:"image",attrs:{src:n.src,alt:n.alt,title:n.title}});
    else richAppend(out,richTextNode(n.text ?? n.code ?? n.tex ?? "",next));
  }
  return out;
}
function richBlocks(blocks,align) {
  const out = [];
  for (const b of blocks) {
    switch (b.type) {
      case "heading": out.push(richContainer("heading",richInlines(b.content),{level:b.level})); break;
      case "blockquote": out.push(richContainer("blockquote",richBlocks(b.children,align))); break;
      case "rule": out.push({type:"horizontalRule"}); break;
      case "codeBlock": out.push(richContainer("codeBlock",b.code ? [richTextNode(b.code)] : [],
        b.language ? {language:b.language} : null)); break;
      case "list": {
        let group;
        for (const item of b.items) {
          const task = !b.ordered && item.checked != null;
          const type = task ? "taskList" : b.ordered ? "orderedList" : "bulletList";
          if (group?.type !== type) {
            group = {type,content:[]};
            if (b.ordered) group.attrs = {start:b.start ?? 1};
            out.push(group);
          }
          group.content.push(richContainer(task ? "taskItem" : "listItem",richBlocks(item.children,align),
            task ? {checked:item.checked} : null));
        }
        break;
      }
      case "table": {
        const rows = [b.head,...(b.rows ?? [])].map((cells,i) => richContainer("tableRow",
          cells.map((cell,j) => {
            const side = b.align?.[j];
            const para = richContainer("paragraph",richInlines(cell.content),
              align && side && side !== "none" ? {textAlign:side} : null);
            return richContainer(i ? "tableCell" : "tableHeader",[para]);
          })));
        out.push(richContainer("table",rows));
        break;
      }
      default: out.push(richContainer("paragraph",richInlines(b.content)));
    }
  }
  return out.length ? out : [{type:"paragraph"}];
}
function richDocument(content,format,align) {
  let blocks;
  if (typeof content === "string") {
    if (format === "markdown") blocks = richBlocks(TextView.parse(content,{math:false,alerts:false}).blocks,align);
    else if (!format || format === "text") blocks = editorText(content).split("\n").map(s =>
      richContainer("paragraph",s ? [richTextNode(s)] : []));
    else throw Error("Unsupported rich document format "+format);
  } else {
    const json = Array.isArray(content) ? content : content?.type === "doc" ? content.content : content ? [content] : [];
    blocks = JSON.parse(JSON.stringify(json ?? []));
  }
  return {type:"doc",content:blocks.length ? blocks : [{type:"paragraph"}]};
}
const richTextBlock = n => n.type === "paragraph" || n.type === "heading" || n.type === "codeBlock";
const richLength = node => node.type === "text" ? node.text.length : 1;
function richIndex(doc) {
  const rows = [];
  let pos = 0, offset = 0;
  function visit(node,parent,index) {
    if (richTextBlock(node)) {
      const text = (node.content ?? []).map(n => n.type === "text" ? n.text : n.type === "hardBreak" ? "\n" : "\ufffc").join("");
      rows.push({node,parent,index,from:pos+1,to:pos+1+text.length,offset,text});
      pos += text.length+2;
      offset += text.length+1;
    } else if (node.content) {
      ++pos;
      node.content.forEach((child,i) => visit(child,node,i));
      ++pos;
    } else ++pos;
  }
  doc.content.forEach((child,i) => visit(child,doc,i));
  return {rows,size:pos,text:rows.map(r => r.text).join("\n")};
}
function richRow(rows,pos,key="from") {
  let lo = 0, hi = rows.length;
  while (lo+1 < hi) {
    const mid = (lo+hi) >>> 1;
    if (pos < rows[mid][key]) hi = mid;
    else lo = mid;
  }
  return rows[lo];
}
function richSlice(row,from,to,dest=[],transform) {
  let at = row.from;
  for (const node of row.node.content ?? []) {
    const end = at+richLength(node);
    if (end > from && at < to && from < to) {
      const slice = node.type !== "text" || (from <= at && to >= end) ? node :
        richTextNode(node.text.slice(Math.max(0,from-at),to-at),node.marks);
      richAppend(dest,transform ? transform(slice) : slice);
    }
    at = end;
    if (at >= to) break;
  }
  return dest;
}
function richRewrite(node,changes) {
  if (changes.has(node)) return changes.get(node);
  if (!node.content || richTextBlock(node)) return node;
  let copy;
  for (let i=0; i<node.content.length; ++i) {
    const prev = node.content[i], next = richRewrite(prev,changes);
    if (next !== prev && !copy) copy = node.content.slice(0,i);
    if (copy) Array.isArray(next) ? copy.push(...next) : copy.push(next);
  }
  return copy ? {...node,content:copy} : node;
}
function richSelection(anchor,head=anchor) {
  return {type:"text",kind:"text",anchor,head,from:Math.min(anchor,head),to:Math.max(anchor,head),empty:anchor === head};
}
const richKit = name => ({name,configure:options => ({name,options})});
export const StarterKit = richKit("starterKit");
export const TableKit = richKit("tableKit");
export class RichEditorPlugin {
  constructor(key) { this.key = key; }
  filterTransaction(fn) { this.filter = fn; return this; }
}
export const markdown = options => Object.assign(new RichEditorPlugin("markdown"),{options});
export const link = options => Object.assign(new RichEditorPlugin("link"),{options});
export const history = options => Object.assign(new RichEditorPlugin("history"),{options});
export const setTextSelection = (anchor,head=anchor) => ({type:"selection",anchor,head});
export const insertText = text => ({type:"insertText",text});
export const toggleMark = (name,attrs) => ({type:"toggleMark",name,attrs});
export const setMark = (name,attrs) => ({type:"setMark",name,attrs});
export const unsetMark = name => ({type:"unsetMark",name});
export const toggleNode = (name,fallback,attrs) => ({type:"toggleNode",name,fallback,attrs});
export const setBlockType = (name,attrs) => ({type:"setBlockType",name,attrs});
export const undo = () => ({type:"undo"});
export const redo = () => ({type:"redo"});
export const createRichEditor = options => new RichEditorSession(options);

function richHas(node,name,attrs) {
  return node.type === name && (!attrs || Object.keys(attrs).every(k => node.attrs?.[k] === attrs[k]));
}
function richMarksAt(row,pos) {
  if (pos <= row.from) return row.node.content?.[0]?.marks ?? [];
  let at = row.from;
  for (const child of row.node.content ?? []) {
    at += richLength(child);
    if (at >= pos) return child.marks ?? [];
  }
  return [];
}

export class RichEditorSession {
  constructor(options={}) {
    this.plugins = options.plugins ?? [];
    const starter = options.extensions?.find(e => e.name === "starterKit")?.options;
    this.doc = richDocument(options.content,options.format,starter?.textAlign !== false);
    this.index = richIndex(this.doc);
    this.selection = richSelection(this.index.rows[0]?.from ?? 0);
    this.depth = this.plugins.find(p => p.key === "history")?.options?.depth ?? 100;
    this.past = [];
    this.future = [];
    this.listeners = new Map();
    this.decorations = new Map();
    this.revision = 0;
  }
  get undoDepth() { return this.past.length; }
  get redoDepth() { return this.future.length; }
  get isEmpty() { return this.doc.content.length === 1 && this.doc.content[0].type === "paragraph" && !this.index.text; }
  get state() { return {doc:this.doc,selection:this.selection}; }
  on(event,fn) {
    let set = this.listeners.get(event);
    if (!set) this.listeners.set(event,set = new Set());
    set.add(fn);
    return () => set.delete(fn);
  }
  emit(event,value) {
    for (const fn of this.listeners.get(event) ?? []) fn(value);
  }
  dispose() {
    this.disposed = true;
    this.listeners.clear();
    this.decorations.clear();
    this.past.length = this.future.length = 0;
  }
  focus() { this.emit("focus"); }
  setDecorations(key,ranges) {
    this.decorations.set(key,ranges);
    this.emit("decorations");
  }
  textBetween(from,to,separator="\n") {
    const parts = [];
    for (const row of this.index.rows) {
      if (row.from >= to) break;
      if (row.to > from) parts.push(row.text.slice(Math.max(0,from-row.from),to-row.from));
    }
    return parts.join(separator);
  }
  isActive(name,attrs) {
    const {from,to,empty} = this.selection;
    if (empty && this.storedMarks?.some(m => richHas(m,name,attrs))) return true;
    for (const row of this.index.rows) {
      if (row.from > to) break;
      if (row.to < from) continue;
      if (richHas(row.node,name,attrs) || richHas(row.parent,name,attrs)) return true;
      if (empty) return (this.storedMarks ?? richMarksAt(row,from)).some(m => richHas(m,name,attrs));
      let at = row.from;
      for (const n of row.node.content ?? []) {
        if (at >= to) break;
        at += richLength(n);
        if (at > from && n.marks?.some(m => richHas(m,name,attrs))) return true;
      }
    }
    return false;
  }
  can(command) { return this.applyCommand(command,false); }
  run(command) { return this.applyCommand(command,true); }
  applyCommand(cmd,commit) {
    if (this.disposed || !cmd) return false;
    const {type,name,attrs} = cmd, {rows,size} = this.index;
    const {from,to,empty} = this.selection;
    let doc = this.doc, selection = this.selection, stored;
    let pop, push;
    if (type === "undo" || type === "redo") {
      pop = type === "undo" ? this.past : this.future;
      push = type === "undo" ? this.future : this.past;
      if (!pop.length) return false;
      ({doc,selection} = pop.at(-1));
    } else if (type === "selection") {
      if (![cmd.anchor,cmd.head].every(p => Number.isInteger(p) && p >= 0 && p <= size)) return false;
      selection = richSelection(cmd.anchor,cmd.head);
    } else {
      const changes = new Map();
      const a = richRow(rows,from), b = richRow(rows,to);
      if (!a || from < a.from || from > a.to || to > b.to) return false;
      if (type === "insertText") {
        if (a.parent !== b.parent) return false;
        const text = editorText(cmd.text);
        const marks = this.storedMarks ?? richMarksAt(a,from);
        const lines = a.node.type === "codeBlock" ? [text] : text.split("\n");
        const blocks = [];
        for (let i=0; i<lines.length; i++) {
          const nodes = i ? [] : richSlice(a,a.from,from);
          richAppend(nodes,richTextNode(lines[i],marks));
          if (i+1 === lines.length) richSlice(b,to,b.to,nodes);
          blocks.push(i ? richContainer("paragraph",nodes) : {...a.node,content:nodes});
        }
        changes.set(a.node,blocks);
        for (let i=a.index+1; i<=b.index; i++) changes.set(a.parent.content[i],[]);
        selection = richSelection(from+text.length+lines.length-1);
      } else if (type === "toggleNode" || type === "setBlockType") {
        const off = type === "toggleNode" && this.isActive(name,attrs);
        const target = off ? cmd.fallback : name;
        if (!richTextBlock({type:target})) return false;
        for (const row of rows) if (row.to >= from && row.from <= to)
          changes.set(row.node,richContainer(target,row.node.content ?? [],off ? null : attrs));
      } else if (type === "toggleMark" || type === "setMark" || type === "unsetMark") {
        const remove = type === "unsetMark" || (type === "toggleMark" && this.isActive(name,attrs));
        const alter = (marks=[]) => {
          const next = marks.filter(m => m.type !== name);
          if (!remove) next.push(attrs ? {type:name,attrs} : {type:name});
          return next;
        };
        if (empty) stored = alter(this.storedMarks ?? richMarksAt(a,from));
        else for (const row of rows) {
          if (row.from >= to || row.to <= from || row.node.type === "codeBlock") continue;
          const nodes = richSlice(row,row.from,from);
          richSlice(row,from,to,nodes,n => n.type === "text" ? richTextNode(n.text,alter(n.marks)) : n);
          richSlice(row,to,row.to,nodes);
          changes.set(row.node,{...row.node,content:nodes});
        }
      } else return false;
      if (!changes.size && !stored) return false;
      doc = richRewrite(doc,changes);
    }
    if (!commit) return true;
    const changed = doc !== this.doc;
    const moved = selection.anchor !== this.selection.anchor || selection.head !== this.selection.head;
    if (!changed && !moved && !stored && !this.storedMarks) return true;
    const tr = {doc,selection,docChanged:changed};
    if (this.plugins.some(p => p.filter?.(tr) === false)) return false;
    if (changed) {
      if (pop) { pop.pop(); push.push(this.state); }
      else {
        this.past.push(this.state);
        if (this.past.length > this.depth) this.past.shift();
        this.future.length = 0;
      }
      this.doc = doc;
      this.index = richIndex(doc);
    }
    this.selection = selection;
    this.storedMarks = stored;
    tr.revision = ++this.revision;
    this.emit("transaction",tr);
    if (changed) this.emit("change",tr);
    if (moved) this.emit("selectionChange",tr);
    this.emit("revision",tr);
    return true;
  }
}
