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
function richDocument(content,format,align,types) {
  let blocks;
  if (typeof content === "string") {
    if (format === "html") blocks = richFromHTML(content,types);
    else if (format === "markdown") blocks = richBlocks(TextView.parse(content,{math:false,alerts:false}).blocks,align);
    else if (!format || format === "text") blocks = editorText(content).split("\n").map(s =>
      richContainer("paragraph",s ? [richTextNode(s)] : []));
    else throw Error("Unsupported rich document format "+format);
  } else {
    const json = Array.isArray(content) ? content : content?.type === "doc" ? content.content : content ? [content] : [];
    blocks = JSON.parse(JSON.stringify(json ?? []));
  }
  return {type:"doc",content:blocks.length ? blocks : [{type:"paragraph"}]};
}
const richTextBlock = n => n.type === "detailsSummary" || n.type === "paragraph" || n.type === "heading" || n.type === "codeBlock";
const richLength = node => node.type === "text" ? node.text.length : 1;
function richNodeSize(node,types) {
  if (node.type === "text") return node.text.length;
  if (types.has(node.type) || node.type === "hardBreak" || node.type === "horizontalRule") return 1;
  return 2+(node.content ?? []).reduce((sum,n) => sum+richNodeSize(n,types),0);
}
// Track stable atom identities across persistent document versions. Positions
// and native offsets can both change without replacing the mounted view.
function richIndex(doc,session) {
  const containers = new Map();
  const rows = [], atoms = new Map(), byKey = new Map(), byPos = new Map();
  function atom(node,parent,index,pos,offset) {
    let key = session.keys.get(node);
    if (!key) {
      key = {id:++session.lastKey};
      session.keys.set(node,key);
    }
    const entry = {key,node,parent,index,pos,offset};
    atoms.set(offset,entry);
    byKey.set(key,entry);
    byPos.set(pos,entry);
  }
  let pos = 0, offset = 0;
  function visit(node,parent,index,list,ordinal) {
    if (richTextBlock(node) || node.content)
      containers.set(node,{parent,pos,depth:(containers.get(parent)?.depth ?? 0)+1});
    if (session.atomTypes.has(node.type)) {
      atom(node,parent,index,pos,offset);
      rows.push({node,parent,index,from:pos,to:pos+1,offset,text:"\ufffc",atom:true});
      ++pos;
      offset += 2;
    } else if (richTextBlock(node)) {
      let text = "";
      let child = 0;
      for (const n of node.content ?? []) {
        if (session.atomTypes.has(n.type)) atom(n,node,child,pos+1+text.length,offset+text.length);
        ++child;
        text += n.type === "text" ? n.text : n.type === "hardBreak" ? "\n" : "\ufffc";
      }
      rows.push({node,parent,index,list,ordinal,from:pos+1,to:pos+1+text.length,offset,text});
      pos += text.length+2;
      offset += text.length+1;
    } else if (node.content) {
      ++pos;
      node.content.forEach((child,i) => visit(child,node,i,parent,index));
      ++pos;
    } else ++pos;
    const entry = containers.get(node);
    if (entry) entry.end = pos-1;
  }
  doc.content.forEach((child,i) => visit(child,doc,i));
  const flat = !session.tableOptions && !atoms.size && rows.length === doc.content.length &&
    rows.every(r => r.parent === doc);
  const result = {rows,containers,atoms,byKey,byPos,size:pos,flat,
    hasLists:!flat && rows.some(r => r.parent.type === "taskItem" || r.parent.type === "listItem"),
    get text() { return this.joined ??= rows.map(r => r.text).join("\n"); }
  };
  if (session.tableOptions) richProjection(result);
  return result;
}
// For edits within one top-level textblock, keep the private row and
// container index. Update it only after filters accept the transaction.
// Pending transactions and command drafts must not mutate a shared index.
function richUpdateRow(index,doc,row) {
  const {containers,rows} = index, node = doc.content[row.index];
  const extent = containers.get(row.node);
  containers.delete(row.node);
  containers.set(node,extent);
  let text = "";
  for (const n of node.content ?? []) text += n.type === "text" ? n.text : n.type === "hardBreak" ? "\n" : "\ufffc";
  const delta = text.length-row.text.length;
  row.node = node;
  row.text = text;
  row.to += delta;
  extent.end += delta;
  index.size += delta;
  index.joined = undefined;
  for (const r of rows) {
    const entry = containers.get(r.node);
    entry.parent = r.parent = doc;
    if (delta && r.index > row.index) {
      r.from += delta;
      r.to += delta;
      r.offset += delta;
      entry.pos += delta;
      entry.end += delta;
    }
  }
  return index;
}
function richRowIndex(rows,pos,key="from") {
  let lo = 0, hi = rows.length;
  while (lo+1 < hi) {
    const mid = (lo+hi) >>> 1;
    if (pos < rows[mid][key]) hi = mid;
    else lo = mid;
  }
  return lo;
}
function richRow(rows,pos,key) {
  return rows[richRowIndex(rows,pos,key)];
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
export const chain = commands => ({type:"chain",commands});
export const setNodeAttribute = (pos,name,value) => ({type:"attributes",pos,attrs:{[name]:value}});
export const setNodeSelection = pos => ({type:"nodeSelection",pos});
export class RichEditorPlugin {
  constructor(key) { this.key = key; }
  appendTransaction(fn) { this.append = fn; return this; }
  captureKeys(keys,handler) {
    this.keys = keys;
    this.handler = handler;
    this.capture ??= signal(false);
    return this;
  }
  get capturing() { return this.capture?.() ?? false; }
  set capturing(value) { (this.capture ??= signal(false)).set(!!value); }
  handlePaste(fn) { this.paste = fn; return this; }
  transformPasted(fn) { this.transform = fn; return this; }
  filterTransaction(fn) { this.filter = fn; return this; }
}
export const markdown = options => Object.assign(new RichEditorPlugin("markdown"),{options});
export const link = options => Object.assign(new RichEditorPlugin("link"),{options});
export const history = options => Object.assign(new RichEditorPlugin("history"),{options});
export const setTextSelection = (anchor,head=anchor) => ({type:"selection",anchor,head});
export const insertContent = (content,format) => ({type:"insertContent",content,format});
export const insertContentAt = (position,content,options) => ({
  type:"insertContent",content,range:typeof position === "number" ? richSelection(position) : position,
  format:options?.format,updateSelection:options?.updateSelection
});
export const insertText = text => ({type:"insertText",text});
export const toggleMark = (name,attrs) => ({type:"toggleMark",name,attrs});
export const setMark = (name,attrs) => ({type:"setMark",name,attrs});
export const unsetMark = name => ({type:"unsetMark",name});
export const toggleNode = (name,fallback,attrs) => ({type:"toggleNode",name,fallback,attrs});
export const setBlockType = (name,attrs) => ({type:"setBlockType",name,attrs});
export function command(name,args) {
  switch (name) {
    case "clearNodes": return clearNodes();
    case "setNode": return setNode(args.name,args.attrs);
    case "toggleWrap": return toggleWrap(args.name,args.attrs);
    case "toggleList": return toggleList(args.listName,args.itemName,args.keepMarks,args.attrs);
    case "joinItemBackward": return joinItemBackward();
    case "joinItemForward": return joinItemForward();
    case "deleteNode": return deleteNode(args.name);
    case "deleteCurrentNode": return deleteCurrentNode();
    case "deleteRange": return deleteRange(args);
    case "cut": return cut(args.range,args.targetPos);
    case "focus": return focus(args?.position);
    case "scrollIntoView": return scrollIntoView();
    case "setMeta": return setMeta(args.key,args.value);
    case "extendMarkRange": return extendMarkRange(args.name,args.attrs);
    case "unsetAllMarks": return unsetAllMarks();
    case "updateAttributes": return updateAttributes(args.name,args.attrs);
    case "resetAttributes": return resetAttributes(args.name,args.attrs);
  }
  if (name === "splitBlock" || name === "newlineInCode") return insertText("\n");
  if (name === "toggleHeading") return toggleNode("heading","paragraph",args);
  if (name === "setHeading" || name === "setParagraph") return setBlockType(name.slice(3).toLowerCase(),args);
  const mark = /^(toggle|set|unset)(Bold|Italic|Strike|Code|Link|Underline)$/.exec(name);
  if (mark) return {type:mark[1]+"Mark",name:mark[2].toLowerCase(),attrs:args};
  return {type:name,args};
}
export const undo = () => ({type:"undo"});
export const redo = () => ({type:"redo"});
export const createRichEditor = options => new RichEditorSession(options);

function richHas(node,name,attrs) {
  return (name == null || node.type === name) && (!attrs || Object.keys(attrs).every(k => node.attrs?.[k] === attrs[k]));
}
// At a cursor, prefer the preceding inline. For a nonempty replacement
// inherit from the first selected inline instead (NSH marks_across).
function richMarksAt(row,pos,session,endRow=row,to=pos) {
  const nodes = row.node.content ?? [];
  let at = row.from;
  for (let i=0; i<nodes.length; ++i) {
    const node = nodes[i];
    at += richLength(node);
    if (at < pos || at === pos && to !== pos) continue;
    const marks = node.marks;
    if (!marks?.length) return [];
    if (to === pos && pos !== row.from && pos < at) return marks;
    let next;
    for (const m of marks) {
      if (!(session?.nonInclusive ? session.nonInclusive.has(m.type) : m.type === "link")) continue;
      if (to === pos) next = pos === row.from ? null : nodes[i+1];
      else {
        let end = endRow.from;
        for (const n of endRow.node.content ?? []) {
          end += richLength(n);
          if (end > to) { next = n; break; }
        }
      }
      return marks.filter(mark => !(session?.nonInclusive ? session.nonInclusive.has(mark.type) : mark.type === "link") ||
        next?.marks?.some(other => richHas(other,mark.type,mark.attrs)));
    }
    return marks;
  }
  return [];
}

// Keep ids distinct across sessions in the same runtime. Only a custom
// dispatcher pays for converting a persistent edit to detached JSON.
let richTransactionId = 0;
function richSteps(editor,cmd,tr) {
  if (tr.steps) return tr.steps;
  if (!tr.docChanged) return [];
  if (cmd.type === "insertText" && !cmd.typing && typeof cmd.text === "string" && !/[\r\n]/.test(cmd.text) &&
      editor.selection.type === "text" && !cmd.range) {
    const {from,to} = editor.selection;
    const row = richRow(editor.index.rows,from);
    if (row && from >= row.from && to <= row.to) {
      const marks = editor.storedMarks ?? richMarksAt(row,from,editor,row,to);
      const step = {stepType:"replace",from,to};
      if (cmd.text) step.slice = {content:[richTextNode(cmd.text,marks)]};
      return [step];
    }
  }
  // Structural commands can rewrite several nodes at once. Preserve
  // shared siblings on either side of the changed block range.
  const old = editor._doc.content, next = tr.doc.content;
  let start = 0, a = old.length, b = next.length, from = 0, to = editor.index.size;
  while (start < a && start < b && old[start] === next[start])
    from += richNodeSize(old[start++],editor.atomTypes);
  while (a > start && b > start && old[a-1] === next[b-1]) {
    to -= richNodeSize(old[--a],editor.atomTypes);
    --b;
  }
  return [{stepType:"replace",from,to,slice:{content:next.slice(start,b)}}];
}
function richTransactionJSON(editor,cmd,entry) {
  const {tr,stored} = entry, {type,anchor,head} = tr.selection;
  const out = {steps:richSteps(editor,cmd,tr),docChanged:tr.docChanged,time:Date.now()};
  if (tr.selection !== editor.selection)
    out.selection = type === "all" ? {type} : type === "node" ? {type,anchor} : {type,anchor,head};
  if (tr.meta) out.meta = tr.meta;
  if (cmd.origin || cmd.typing) out.origin = tr.origin;
  if (stored !== undefined) out.storedMarks = stored;
  return out;
}

// History compares the first changed range of this transaction with the
// previous transaction's final ranges. Keep offsets only, never the command
// or the inserted slice. A replaceAround has two ranges around its gap.
function richHistoryChange(session,cmd,from,to,head) {
  const time = Date.now(), composition = cmd.meta?.composition;
  const steps = cmd.steps;
  if (steps?.length) {
    const first = steps[0], last = steps.at(-1), s = last.slice;
    let end = last.from-(s?.openStart ?? 0)-(s?.openEnd ?? 0);
    for (const n of s?.content ?? []) end += richNodeSize(n,session.atomTypes);
    const before = first.stepType === "replaceAround" ?
      [first.from,first.gapFrom,first.gapTo,first.to] : [first.from,first.to];
    const after = [last.from,end];
    if (last.stepType === "replaceAround") {
      const gap = last.gapTo-last.gapFrom;
      after[1] = last.from+last.insert;
      after.push(after[1]+gap,end+gap);
    }
    return {time,composition,before,after,multiple:steps.length > 1};
  }
  if (cmd.type === "insertText" && head >= from)
    return {time,composition,before:[from,to],after:[from,head]};
  if (cmd.type === "deleteRange") return {time,composition,before:[from,to],after:[from,from]};
}
function richSameGroup(prev,next,delay) {
  if (!prev || !next) return false;
  if (Number.isInteger(next.composition) && next.composition === prev.composition) return true;
  if (prev.time+delay < next.time) return false;
  const a = prev.after, b = next.before;
  for (let i=0; i<a.length; i+=2)
    for (let j=0; j<b.length; j+=2)
      if (a[i] <= b[j+1] && b[j] <= a[i+1]) return true;
  return false;
}

// A snapshot describes the change from its document to the current one.
// Adjacent typing widens one span, independent of the number of keystrokes.
function richHistorySpan(prev,change) {
  if (!change || change.multiple || change.before.length !== 2) return null;
  const [from,to] = change.before, end = change.after[1];
  if (!prev) return {from,to,end};
  if (prev.end < from || prev.from > to) return null;
  prev.from = Math.min(prev.from,from);
  prev.to += Math.max(0,to-prev.end);
  prev.end = end+Math.max(0,prev.end-to);
  return prev;
}

// NSH maps skipped edits through history. Defer touching older documents
// until undo/redo reaches them. Only the exposed frame on each branch needs
// the patch, mapped into its saved coordinates. Never mutate a saved tree.
function richQueuePatch(frame,step,delta) {
  const span = frame?.span;
  if (!span) return;
  let {from,to} = step;
  if (to <= span.from) {
    span.from += delta;
    span.to += delta;
    span.end += delta;
  } else if (from >= span.end) {
    from += span.to-span.end;
    to += span.to-span.end;
  } else {
    span.end += delta;
    return;
  }
  (frame.patches ??= []).push({step:{...step,from,to},delta});
}
function richRestore(session,frame) {
  if (!frame.patches) return frame;
  const draft = Object.create(session);
  draft._doc = frame.doc;
  draft.selection = frame.selection;
  draft.index = richIndex(frame.doc,draft);
  for (const {step} of frame.patches) {
    const {doc,selection,prepared} = richReplaceStep(draft,step);
    draft._doc = doc;
    draft.selection = selection;
    draft.index = prepared;
  }
  return {doc:draft._doc,selection:draft.selection,prepared:draft.index};
}

export class RichEditorSession {
  constructor(options={},ownedByView=false) {
    this.schema = options.schema && (options.schema instanceof RichSchema ? retainDefinition(options.schema) : defineSchema(options.schema));
    richInstall(this,options);
    if (this.schema) this.nonInclusive = new Set(Object.entries(this.schema.spec.marks ?? {})
      .filter(([,spec]) => spec.inclusive === false).map(([name]) => name));
    const starter = this.extensions.find(e => e.name === "starterKit")?.options;
    this.keys = new WeakMap();
    this.lastKey = 0;
    this.atomTypes = new Map(this.schema?.atoms ?? [["image",{}]]);
    for (const e of this.extensions) {
      if (e.mark?.inclusive === false) (this.nonInclusive ??= new Set(["link"])).add(e.name);
      if (e.addNodeView && e.node?.content) throw Error("Node views require atoms without content");
      if (e.node && !e.node.content) this.atomTypes.set(e.name,e.node);
    }
    this.rules = this.plugins.flatMap(p => p.options?.rules ?? []).map(r=>({...r,pattern:new RegExp(r.pattern)}));
    this.linkOptions = this.plugins.find(p=>p.key === "link")?.options;
    this.countOptions = this.plugins.find(p=>p.key === "characterCount")?.options;
    this.characterLimit = this.countOptions?.limit ?? null;
    this.searchOptions = this.plugins.find(p=>p.key === "search")?.options;
    if (this.searchOptions)
      this.searchState = richSearchState(this.searchOptions.initialQuery,this.searchOptions.initialRange);
    for (const p of this.plugins) if (p.key === "suggestion") {
      this.suggestions ??= new Map();
      const key = p.options.key ?? "suggestion";
      if (this.suggestions.has(key)) throw Error("Duplicate suggestion key "+key);
      this.suggestions.set(key,{options:p.options,capture:signal(0)});
    }
    for (const p of this.plugins)
      for (const binding of Object.values(p.options?.bindings ?? {})) this.validateCommand(binding);
    this.snapshot = options.doc != null;
    this._doc = this.schema ? this.schema.parse(options.doc ?? options.content,options.format) : richDocument(options.doc ?? options.content,options.format,starter?.textAlign !== false || this.extensions.some(e => e.name === "textAlign"),this.atomTypes);
    this.prepareNodes(this._doc);
    this.composing = false;
    this._editable = signal(ownedByView || options.editable !== false);
    this.index = richIndex(this._doc,this);
    if (this.characterLimit != null && this.countOptions.autoTrim !== false && this.characters() > this.characterLimit) {
      let excess = this.characters()-this.characterLimit;
      const changes = new Map();
      for (const row of this.index.rows) {
        if (excess <= 0) break;
        if (row.atom) continue;
        let n = Math.min(excess,row.text.length);
        if (/[\udc00-\udfff]/.test(row.text[n])) ++n;
        changes.set(row.node,{...row.node,content:richSlice(row,row.from+n,row.to)});
        excess -= n;
      }
      this._doc = richRewrite(this._doc,changes);
      this.index = richIndex(this._doc,this);
    }
    this.selection = richSelection(this.index.rows[0]?.from ?? 0);
    // An explicit plugin list replaces the default starter plugins. An
    // extension manager contributes only the plugins it installed.
    const historyPlugin = this.plugins.find(p => p.key === "history" || p.key === "starterKit");
    this.depth = historyPlugin || options.plugins == null && options.extensions == null ?
      historyPlugin?.options?.depth ?? 100 : 0;
    this.historyDelay = historyPlugin?.options?.newGroupDelay ?? 500;
    this.past = [];
    this.future = [];
    this.listeners = new Map();
    this.decorations = new Map();
    this.revision = 0;
    if (this.suggestions) richUpdateSuggestions(this);
  }
  prepareNodes(doc) {
    {
      const defaults = node => {
        if (node.type === "details") {
          if (!this.hasDetails) throw Error("Details extension required");
          if (node.content?.length !== 2 || node.content[0].type !== "detailsSummary" ||
              node.content[1].type !== "detailsContent" || !node.content[1].content?.length)
            throw Error("Invalid details content");
          node.attrs = {open:true,...node.attrs};
        }
        const schema = this.atomTypes.get(node.type);
        if (schema?.attrs) {
          node.attrs ??= {};
          for (const [name,spec] of Object.entries(schema.attrs)) {
            if (!(name in node.attrs)) {
              if (!("default" in spec)) throw Error("Missing attribute "+name+" for "+node.type);
              node.attrs[name] = spec.default;
            }
          }
        }
        if (this.atomTypes.size > 1 || !richTextBlock(node)) node.content?.forEach(defaults);
      };
      defaults(doc);
    }
  }
  // Walk a single root-to-leaf path, using the index for subtree sizes.
  position(pos,path) {
    if (!Number.isInteger(pos) || pos < 0 || pos > this.index.size) throw RangeError("Invalid document position "+pos);
    const {containers} = this.index;
    let parent = this._doc, start = 0, end = this.index.size, depth = 0;
    for (;;) {
      let at = start, index = 0;
      const nodes = parent.content ?? [];
      for (; index < nodes.length; ++index) {
        const n = nodes[index], entry = containers.get(n);
        const next = entry ? entry.end+1 : at+richLength(n);
        if (pos < next) break;
        at = next;
      }
      const child = nodes[index];
      if (path) path.push({parent,index});
      if (pos === at || !containers.has(child))
        return {parent,child,index,start,end,depth,at};
      parent = child;
      start = at+1;
      end = containers.get(child).end;
      ++depth;
    }
  }
  nodeAt(pos) {
    const {child} = this.position(pos);
    return child ? JSON.parse(JSON.stringify(child)) : null;
  }
  resolve(pos) {
    const {parent,index,start,end,depth} = this.position(pos);
    const marks = richTextBlock(parent) ? richMarksAt({node:parent,from:start},pos,this) : [];
    return {pos,index,start,end,depth,parent:parent.type,parentOffset:pos-start,marks:JSON.parse(JSON.stringify(marks))};
  }
  findParentNode(name,pos=this.selection.from) {
    const {rows,size,containers} = this.index;
    if (!Number.isInteger(pos) || pos < 0 || pos > size) throw RangeError("findParentNode: invalid position");
    let node = this.position(pos).parent;
    while (containers.has(node)) {
      const entry = containers.get(node);
      if (entry.pos < pos && pos <= entry.end && node.type === name)
        return {pos:entry.pos,start:entry.pos+1,depth:entry.depth,node:JSON.parse(JSON.stringify(node))};
      node = entry.parent;
    }
    return null;
  }
  characters(mode=this.countOptions?.mode ?? "textSize") { return richCount(this.index,mode); }
  words() { return editorWords(this.index.text); }
  getAttributes(name) {
    const {from,to,empty} = this.selection;
    const row = richRow(this.index.rows,from);
    if (!row) return {};
    const mark = (empty ? this.storedMarks ?? richMarksAt(row,from,this) :
      richSlice(row,from,to).flatMap(n=>n.marks ?? [])).find(m=>m.type === name);
    if (mark) return {...mark.attrs};
    return {...this.findParentNode(name,from)?.node.attrs};
  }
  getMarkRange(pos,name,attrs) {
    this.position(pos);
    this.validateCommand(setMark(name));
    const row = richRow(this.index.rows,pos);
    if (!row || pos < row.from || pos > row.to) return null;
    let start, at = row.from;
    for (const n of row.node.content ?? []) {
      if (n.marks?.some(m=>richHas(m,name,attrs))) start ??= at;
      else {
        if (start != null && start <= pos && pos <= at) return {from:start,to:at};
        start = null;
      }
      at += richLength(n);
    }
    return start != null && start <= pos ? {from:start,to:at} : null;
  }
  suggestion(key="suggestion") {
    const state = this.suggestions?.get(key)?.state;
    return state ? {...state,range:{...state.range}} : null;
  }
  getSearchState() {
    return this.searchState ? richSearchState(this.searchState.query,this.searchState.range) : null;
  }
  getMatchHighlights() { return richMatches(this).map(({from,to}) => ({from,to})); }
  setContent(content,format) {
    this.run({type:"setContent",content,format});
  }
  insertContent(content,format) { return this.run(insertContent(content,format)); }
  validateCommand(cmd) {
    if (cmd.commands) for (const part of cmd.commands) this.validateCommand(part);
    if (cmd.name && (this.schema || this.disabledTypes)) {
      const mark = ["toggleMark","setMark","unsetMark","extendMarkRange"].includes(cmd.type) ||
        (["updateAttributes","resetAttributes"].includes(cmd.type) && this.schema?.marks.includes(cmd.name));
      if (this.disabledTypes?.has(cmd.name) || this.schema && !(mark ? this.schema.marks : this.schema.nodes).includes(cmd.name))
        throw TypeError("Unknown "+(mark ? "mark " : "node ")+cmd.name);
    }
  }
  get dispatchTransaction() { return this.dispatcher ?? null; }
  set dispatchTransaction(fn) {
    this.dispatcher = fn;
  }
  applyTransaction(tr) { this.receiveTransaction(tr,true); }
  dispatch(tr) { this.receiveTransaction(tr,false); }
  receiveTransaction(tr,bypass) {
    const entry = this.pending?.get(tr.id);
    if (entry) {
      this.pending.delete(tr.id);
      if (!bypass && this.dispatcher) return this.deferTransaction(entry);
      // A selection change advances the revision without invalidating
      // the document a transaction was prepared against.
      if (entry.before !== this._doc && JSON.stringify(entry.before) !== JSON.stringify(this._doc))
        throw Error("the transaction was not started from this state");
      return this.commit(entry);
    }
    // Consumed and evicted ids are ordinary transaction JSON again.
    const parts = (tr.steps ?? []).map(step => {
      if (step.stepType !== "replace" && step.stepType !== "replaceAround")
        throw Error("Unsupported rich transaction step "+step.stepType);
      return {type:"replaceStep",step};
    });
    if (tr.selection) {
      const s = tr.selection;
      parts.push(s.type === "all" ? selectAll() : s.type === "node" ? setNodeSelection(s.anchor) : setTextSelection(s.anchor,s.head));
    }
    return this.run({...chain(parts),strict:true,steps:tr.steps,meta:tr.meta,
      origin:tr.origin ?? "api",storedMarks:tr.storedMarks,bypass});
  }
  pasteHTML(html) {
    if (!this.isEditable || this.disposed || !html) return false;
    const content = richFromHTML(html,this.atomTypes);
    if (!content.length) return false;
    const plain = richPlain(content,this.atomTypes);
    return this.acceptPaste(content,plain,html);
  }
  pasteText(text) {
    if (!this.isEditable || this.disposed || !text) return false;
    if (this.characterLimit != null && this.selection.empty) {
      text = richCut(text,this.characterLimit-this.characters());
      if (!text) return false;
    }
    if (this.linkOptions?.linkOnPaste !== false && this.linkOptions && !this.selection.empty &&
        /^\w+:\S+$/.test(text) && richAllowed(text,this.linkOptions)) return this.run(setLink({href:text}));
    if (!this.plugins.some(p => p.paste || p.transform)) return this.run({...insertText(text),origin:"paste"});
    return this.acceptPaste(richDocument(text).content,text,"");
  }
  acceptPaste(content,text,html) {
    let slice = {content,openStart:1,openEnd:1};
    for (const p of this.plugins) if (p.transform) slice = p.transform(slice);
    for (const p of this.plugins) if (p.paste?.(slice,{text,html})) return true;
    if (!html && !this.plugins.some(p => p.transform)) return this.run({...insertText(text),origin:"paste"});
    return !!slice.content?.length && this.run({...insertContent(slice.content),origin:"paste"});
  }
  // Explicit document input follows nsh's JSON snapshot contract. Model
  // consumers can patch a draft without writing through to the undo stack.
  getMarkdown() { return richMarkdown(this._doc.content,this.atomTypes); }
  getHTML() { return richHTML(this._doc.content,this.atomTypes); }
  getText() { return this.index.atoms.size || this.tableOptions ? richPlain(this._doc.content,this.atomTypes) : this.index.text; }
  getJSON() { return JSON.parse(JSON.stringify(this._doc)); }
  get doc() { return this.snapshot ? this.getJSON() : this._doc; }
  get isEditable() { return this._editable(); }
  setEditable(value) {
    if (typeof value !== "boolean") throw TypeError("Expected a boolean");
    this._editable.set(value);
  }
  get undoDepth() { return this.past.length; }
  get redoDepth() { return this.future.length; }
  get isEmpty() { return this._doc.content.length === 1 && this._doc.content[0].type === "paragraph" && !this.index.text; }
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
    this.dispatchTransaction = null;
    this.pending?.clear();
    this.listeners.clear();
    this.decorations.clear();
    this.past.length = this.future.length = 0;
  }
  focus() { this.emit("requestFocus"); }
  blur() { this.emit("requestBlur"); }
  coordsAtPos(pos) {
    this.position(pos);
    if (!this.fragments?.length) return null;
    const offset = richOffset(this.index,pos);
    const row = richRow(this.index.rows,pos);
    for (let i=this.fragments.length-1; i>=0; i--) {
      const line = this.fragments[i];
      if (offset < line[2]) continue;
      if (line[2] < row.offset || offset > line.at(-1)) return null;
      for (let j=line.length-1; j>=4; j-=2)
        if (line[j] <= offset) return {x:line[j-1],y:line[0],width:0,height:line[1]-line[0]};
    }
    return null;
  }
  nodeRect(pos) {
    const {child} = this.position(pos);
    if (!child || !this.fragments?.length) return null;
    const extent = this.index.containers.get(child);
    if (!extent && !this.index.byPos.has(pos)) return null;
    const start = richOffset(this.index,pos+Number(!!extent));
    const end = richOffset(this.index,extent?.end ?? pos);
    const lines = this.fragments.filter(l => l[2] >= start && l[2] <= end);
    if (!lines.length) return null;
    return {x:0,y:lines[0][0],width:this.placement.width,height:lines.at(-1)[1]-lines[0][0]};
  }
  pageRect(rect) {
    const page = this.placement?.page;
    return page && rect ? {...rect,x:rect.x+page[0],y:rect.y+page[1]} : null;
  }
  pageCoordsAtPos(pos) { return this.pageRect(this.coordsAtPos(pos)); }
  pageNodeRect(pos) { return this.pageRect(this.nodeRect(pos)); }
  selectionRect() {
    const {from,to,type} = this.selection;
    if (type === "node") return this.nodeRect(from);
    const a = this.coordsAtPos(from), b = this.coordsAtPos(to);
    if (!a || !b) return null;
    return a.y === b.y ? {...a,x:Math.min(a.x,b.x),width:Math.abs(a.x-b.x)} :
      {x:0,y:a.y,width:this.placement.width,height:b.y+b.height-a.y};
  }
  posAtPageCoords({x,y}) {
    const page = this.placement?.page;
    return page ? this.posAtCoords({x:x-page[0],y:y-page[1]}) : null;
  }
  dragBlock(pos,page) {
    const {depth,index} = this.position(pos);
    if (!depth && this.pageNodeRect(pos) && this.run(setNodeSelection(pos)))
      this.drag = {index,page,doc:this._doc};
  }
  dragTo(page) {
    const drag = this.drag;
    if (!drag || drag.doc !== this._doc || drag.page.x === page.x && drag.page.y === page.y) return;
    const pos = this.posAtPageCoords(page);
    if (pos == null) return;
    let node = richRow(this.index.rows,pos).node;
    while (this.index.containers.has(node) && this.index.containers.get(node).depth > 1)
      node = this.index.containers.get(node).parent;
    const index = this._doc.content.indexOf(node);
    if (index < 0) return;
    const box = this.pageNodeRect(this.index.containers.get(node)?.pos ?? pos);
    if (box) drag.target = index+Number(page.y >= box.y+box.height/2);
  }
  endDrag() {
    const drag = this.drag;
    this.drag = null;
    if (!drag || drag.target == null || drag.doc !== this._doc || !this.isEditable) return;
    const {target,index} = drag;
    const to = target > index ? target-1 : target;
    if (index === to) return;
    const content = this._doc.content.slice();
    content.splice(to,0,...content.splice(index,1));
    const pos = content.slice(0,to).reduce((n,c)=>n+richNodeSize(c,this.atomTypes),0);
    this.run({type:"document",doc:{...this._doc,content},selection:{...richSelection(pos,pos+richNodeSize(content[to],this.atomTypes)),type:"node",kind:"node"}});
  }
  posAtCoords({x,y}) {
    const lines = this.fragments;
    if (!lines?.length) return null;
    const line = lines.find(r => r[1] > y) ?? lines.at(-1);
    let at = line[2], distance = Infinity;
    for (let i=3; i<line.length; i+=2) {
      const d = Math.abs(line[i]-x);
      if (d < distance) { distance = d; at = line[i+1]; }
    }
    return richPos(this.index,at);
  }
  setDecorations(key,ranges) {
    this.decorations.set(key,ranges);
    this.emit("decorations");
  }
  textBetween(from=0,to=this.index.size,separator="\n") {
    const parts = [];
    for (const row of this.index.rows) {
      if (row.from >= to) break;
      if (row.to <= from) continue;
      const start = Math.max(0,from-row.from);
      let text = row.text.slice(start,to-row.from);
      if (this.index.atoms.size) text = text.replace(/\ufffc/g,(raw,i) => {
        const entry = this.index.atoms.get(row.offset+start+i);
        if (!entry) return raw;
        return richAtomText(this.atomTypes,entry.node);
      });
      parts.push(text);
    }
    return parts.join(separator);
  }
  isActive(name,attrs) {
    const {from,to,empty} = this.selection;
    if (empty && this.storedMarks?.some(m => richHas(m,name,attrs))) return true;
    for (const row of this.index.rows) {
      if (row.from > to) break;
      if (row.to < from) continue;
      if (richHas(row.node,name,attrs)) return true;
      for (let n=row.parent; n; n=this.index.containers.get(n)?.parent)
        if (richHas(n,name,attrs)) return true;
      if (empty) return (this.storedMarks ?? richMarksAt(row,from,this)).some(m => richHas(m,name,attrs));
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
    this.validateCommand(cmd);
    const {type,name,attrs} = cmd, {rows,size} = this.index;
    const {from,to,empty} = cmd.range ?? this.selection;
    let doc = this._doc, selection = this.selection, stored;
    let pop, push, prepared, editedRow;
    if (this.custom && Object.hasOwn(this.custom,type)) {
      const custom = this.custom[type];
      if (this.resolving?.has(type)) throw TypeError("Recursive command "+type);
      (this.resolving ??= new Set()).add(type);
      try { return this.applyCommand(typeof custom === "function" ? custom(cmd.args) : custom,commit); }
      finally { this.resolving.delete(type); }
    }
    if (type === "focus" || type === "setMeta" || type === "scrollIntoView") {
      stored = this.storedMarks;
      if (type === "focus" && cmd.position != null) {
        const lo = rows[0]?.from ?? 0, hi = rows.at(-1)?.to ?? 0, pos = cmd.position;
        if (pos === "all") selection = richSelection(lo,hi);
        else if (pos === "start" || pos === "end") selection = richSelection(pos === "start" ? lo : hi);
        else if (Number.isInteger(pos)) selection = richSelection(Math.max(lo,Math.min(hi,pos)));
        else return false;
        if (selection.head !== this.selection.head || selection.anchor !== this.selection.anchor) stored = undefined;
      }
    } else if (type === "deleteNode" || type === "deleteCurrentNode" || type === "deleteRange" || type === "cut") {
      const result = richRangeEdit(this,cmd);
      if (!result) return false;
      ({doc,selection,prepared} = result);
      if (result.steps) cmd = {...cmd,steps:result.steps};
    } else if (type === "extendMarkRange") {
      const range = this.getMarkRange(from,name,attrs);
      if (range && range.to >= to) selection = richSelection(range.from,range.to);
    } else if (type === "unsetAllMarks" || type === "updateAttributes" || type === "resetAttributes") {
      if (type === "unsetAllMarks" && empty) return true;
      doc = richAttributeEdit(this,cmd);
      if (!doc) return false;
    } else if (type === "table") {
      const result = richTableEdit(this,cmd);
      if (!result) return false;
      ({doc,selection} = result);
    } else if (type === "limit") {
      if (!this.countOptions || cmd.limit != null && (!Number.isInteger(cmd.limit) || cmd.limit < 0)) return false;
      stored = this.storedMarks;
    } else if (type === "dismiss" || type === "suggestionOpen" || type === "replaceSuggestion" || type === "suggestionKey") {
      const key = cmd.key ?? "suggestion", state = this.suggestions?.get(key)?.state;
      if (!state?.active) return false;
      if (type === "replaceSuggestion")
        return this.applyCommand({...insertContent(cmd.content),range:state.range},commit);
      cmd = {...cmd,suggestion:{...cmd,key}};
      stored = this.storedMarks;
    } else if (type === "searchState") {
      if (!this.searchOptions) return false;
      cmd = {...cmd,searchState:richSearchState(cmd.query,cmd.range)};
      stored = this.storedMarks;
    } else if (type === "searchFind" || type === "searchReplace") {
      return richSearchCommand(this,cmd,commit);
    } else if (type === "document") {
      doc = cmd.doc;
      if (cmd.replaceAll) {
        prepared = richIndex(doc,this);
        selection = richSelection(prepared.rows.at(-1)?.to ?? 0);
      } else selection = cmd.selection ?? selection;
    } else if (type === "first") {
      for (const part of cmd.commands) if (this.applyCommand(part,commit)) return true;
      return false;
    } else if (type === "setContent" || (type === "insertText" && selection.type === "all")) {
      const text = type === "insertText" ? cmd.text : cmd.content;
      doc = this.schema ? this.schema.parse(text,cmd.format) : richDocument(text,cmd.format,true,this.atomTypes);
      this.prepareNodes(doc);
      prepared = richIndex(doc,this);
      selection = richSelection(type === "insertText" ? prepared.rows.at(-1)?.to ?? 0 : prepared.rows[0]?.from ?? 0);
    } else if (type === "selectAll") {
      selection = {...richSelection(0,size),type:"all",kind:"all"};
    } else if (["clearNodes","setNode","toggleList","toggleWrap","joinItemBackward","joinItemForward"].includes(type)) {
      const result = richBlockEdit(this,cmd);
      if (!result) return false;
      ({doc,selection,prepared} = result);
      if (cmd.keepMarks) stored = this.storedMarks ?? richMarksAt(richRow(rows,from),from,this);
    } else if (["wrapIn","wrapInList","lift","liftListItem","sinkListItem","splitListItem"].includes(type)) {
      const result = richStructural(this,cmd);
      if (!result) return false;
      ({doc,selection} = result);
    } else if (type === "chain") {
      // Stage edits on the same persistent tree. Only the resulting
      // transaction reaches filters, listeners and the real undo stack.
      const draft = Object.assign(Object.create(RichEditorSession.prototype),this,{
        suggestions:this.suggestions && new Map([...this.suggestions].map(([k,e])=>[k,{...e,capture:signal(0)}])),
        plugins:[],listeners:new Map(),past:[],future:[],depth:0,dispatcher:null,trailing:false,group:{}
      });
      for (const part of cmd.commands) {
        if (!draft.run(part)) {
          if (cmd.strict) throw Error("Cannot apply rich transaction");
          return false;
        }
      }
      if (commit) this.lastKey = draft.lastKey;
      if (draft.group.meta || draft.group.scroll) cmd = {...cmd,
        meta:{...cmd.meta,...draft.group.meta},scroll:cmd.scroll || draft.group.scroll};
      prepared = draft.index;
      doc = draft._doc;
      selection = draft.selection;
      stored = cmd.storedMarks === undefined ? draft.storedMarks : cmd.storedMarks;
    } else if (type === "replaceStep") {
      ({doc,selection,prepared} = richReplaceStep(this,cmd.step));
    } else if (type === "insertContent" || type === "replace") {
      if (typeof cmd.content === "string" && !cmd.format)
        return this.applyCommand({...insertText(cmd.content),range:cmd.range,origin:cmd.origin,updateSelection:cmd.updateSelection},commit);
      if (!Number.isInteger(from) || !Number.isInteger(to) || from < 0 || to < from || to > size) return false;
      if (typeof cmd.content === "string" && cmd.format === "json") cmd = {...cmd,content:JSON.parse(cmd.content)};
      const tree = Array.isArray(cmd.content) && !cmd.content.length ?
        {type:"doc",content:[]} : richDocument(cmd.content,cmd.format,false,this.atomTypes);
      this.prepareNodes(tree);
      const nodes = tree.content;
      const inline = n => n.type === "text" || n.type === "hardBreak" || n.type === "image" ||
        this.atomTypes.get(n.type)?.inline;
      const changes = new Map();
      const row = richRow(rows,from);
      if (row && !row.atom && from >= row.from && to <= row.to) {
        const left = richSlice(row,row.from,from), right = richSlice(row,to,row.to);
        if (nodes.every(inline)) {
          for (const n of nodes) richAppend(left,n);
          for (const n of right) richAppend(left,n);
          changes.set(row.node,{...row.node,content:left});
          selection = richSelection(from+nodes.reduce((sum,n) => sum+richLength(n),0));
        } else if (row.node.type === "detailsSummary" && type === "insertContent" && !nodes.some(inline)) {
          // The summary and body form an isolating pair. A block that
          // cannot fit inside the title belongs after the complete fold.
          const at = this.index.containers.get(row.parent).end+1;
          changes.set(row.parent,[row.parent,...nodes]);
          selection = richSelection(at+nodes.reduce((n,c)=>n+richNodeSize(c,this.atomTypes),0));
        } else if (type === "insertContent" && !nodes.some(inline)) {
          const blocks = nodes.slice();
          if (blocks[0].type === "paragraph")
            blocks[0] = {...row.node,content:left.concat(blocks[0].content ?? [])};
          else if (left.length) blocks.unshift({...row.node,content:left});
          let at = row.from-1;
          for (const block of blocks) at += richNodeSize(block,this.atomTypes);
          if (richTextBlock(blocks.at(-1))) {
            const last = blocks.at(-1);
            last.content = (last.content ?? []).concat(right);
            --at;
          } else if (right.length) {
            blocks.push({...row.node,content:right});
            ++at;
          }
          changes.set(row.node,blocks);
          selection = richSelection(at);
        } else return false;
      } else {
        // Closed block slices replace complete siblings, never half a node.
        if (nodes.some(inline)) return false;
        let at = 0, index = 0;
        const advance = limit => {
          while (at < limit && index < doc.content.length)
            at += richNodeSize(doc.content[index++],this.atomTypes);
          return at === limit;
        };
        if (!advance(from)) return false;
        const first = index;
        if (!advance(to)) return false;
        const next = doc.content.slice();
        next.splice(first,index-first,...nodes);
        changes.set(doc,{...doc,content:next.length ? next : [{type:"paragraph"}]});
        selection = richSelection(from+nodes.reduce((sum,n) => sum+richNodeSize(n,this.atomTypes),0));
      }
      doc = richRewrite(doc,changes);
    } else if (type === "nodeSelection") {
      const {child} = this.position(cmd.pos);
      if (!child || child.type === "text") return false;
      selection = {...richSelection(cmd.pos,cmd.pos+richNodeSize(child,this.atomTypes)),type:"node",kind:"node"};
    } else if (type === "attributes" || type === "deleteAtom") {
      const item = this.index.byPos.get(cmd.pos);
      if (!item) {
        const row = richRow(rows,cmd.pos+1);
        if (type !== "attributes" || !row || row.atom || row.from !== cmd.pos+1) return false;
        doc = richRewrite(doc,new Map([[row.node,{...row.node,attrs:{...row.node.attrs,...attrs}}]]));
      } else {
        const {key,parent,node,index,pos} = item;
        const remove = type === "deleteAtom";
        const updated = {...node,attrs:{...node.attrs,...attrs}};
        if (!remove) this.keys.set(updated,key);
        const changes = new Map();
        if (richTextBlock(parent)) {
          const content = parent.content.slice();
          if (remove) content.splice(index,1);
          else content[index] = updated;
          changes.set(parent,{...parent,content});
        } else {
          changes.set(node,!remove ? updated : parent.content.length === 1 ? {type:"paragraph"} : []);
        }
        doc = richRewrite(doc,changes);
        if (remove) {
          const map = p => p > pos ? p-1 : p;
          selection = richSelection(map(selection.anchor),map(selection.head));
        }
      }
    } else if (type === "undo" || type === "redo") {
      pop = type === "undo" ? this.past : this.future;
      push = type === "undo" ? this.future : this.past;
      if (!pop.length) return false;
      if (!commit) return true;
      ({doc,selection,prepared} = richRestore(this,pop.at(-1)));
    } else if (type === "toggleTask") {
      const item = cmd.item;
      if (item?.type !== "taskItem") return false;
      doc = richRewrite(doc,new Map([[item,{...item,attrs:{...item.attrs,checked:!item.attrs?.checked}}]]));
      if (doc === this._doc) return false;
    } else if (type === "selection") {
      if (![cmd.anchor,cmd.head].every(p => Number.isInteger(p) && p >= 0 && p <= size)) return false;
      selection = richSelection(cmd.anchor,cmd.head);
    } else {
      const changes = new Map();
      const a = richRow(rows,from), b = richRow(rows,to);
      if (!a || a.atom || b.atom || from < a.from || from > a.to || to > b.to) return false;
      if (type === "insertText" && (a.parent !== b.parent ||
          (a !== b && !cmd.text && from === a.from && to === b.from))) {
        const result = richFitRange(this,a,b,from,to,editorText(cmd.text));
        if (!result) return false;
        ({selection,prepared} = result);
        cmd = {...cmd,steps:result.steps};
        changes.set(doc,result.doc);
      } else if (type === "insertText") {
        const text = editorText(cmd.text);
        const marks = this.storedMarks ?? richMarksAt(a,from,this,b,to);
        const lines = a.node.type === "codeBlock" ? [text] : text.split("\n");
        const blocks = [];
        for (let i=0; i<lines.length; i++) {
          const nodes = i ? [] : richSlice(a,a.from,from);
          richAppend(nodes,richTextNode(lines[i],marks));
          if (i+1 === lines.length) richSlice(b,to,b.to,nodes);
          blocks.push(i ? richContainer("paragraph",nodes) : {...a.node,content:nodes});
        }
        if (this.linkOptions && this.linkOptions.autolink !== false && /\s$/.test(text) && a.node.type !== "codeBlock")
          richAutoLink(blocks[0],this.linkOptions);
        changes.set(a.node,blocks);
        for (let i=a.index+1; i<=b.index; i++) changes.set(a.parent.content[i],[]);
        let cursor = from+text.length+lines.length-1;
        if (cmd.typing && (this.inputRules || this.rules.length) && lines.length === 1 && text && to === a.to &&
            a === b && a.node.type !== "codeBlock") {
          const block = blocks[0], tail = block.content?.at(-1);
          if (tail?.type === "text" && !tail.marks?.length) {
            const atStart = block.type === "paragraph" && block.content.length === 1;
            const title = atStart && /^(#{1,6}) /.exec(tail.text);
            const fence = atStart && /^\x60{3}([\w+#.-]*)\s$/.exec(tail.text);
            const transformed = this.rules.length && richTransform(block,tail,this.rules);
            if (transformed) {
              blocks[0] = transformed.block;
              cursor += transformed.delta;
              stored = [];
            } else if (fence) {
              blocks[0] = richContainer("codeBlock",[],fence[1] ? {language:fence[1]} : null);
              cursor -= tail.text.length;
              stored = [];
            } else if (title) {
              const level = title[1].length, rest = tail.text.slice(level+1);
              blocks[0] = richContainer("heading",rest ? [richTextNode(rest)] : [],{level});
              cursor -= level+1;
            } else {
              const match = /(\*\*|~~|\x60|\*)([^*~\x60\n]+)\1$/.exec(tail.text);
              if (match && !(match[1] === "*" && tail.text[match.index-1] === "*") &&
                  tail.text[match.index-1] !== "\\") {
                const type = {"**":"bold","*":"italic","~~":"strike","\x60":"code"}[match[1]];
                block.content.pop();
                richAppend(block.content,richTextNode(tail.text.slice(0,match.index)));
                richAppend(block.content,richTextNode(match[2],[{type}]));
                cursor -= match[1].length*2;
                stored = [];
              }
            }
          }
        }
        selection = richSelection(cursor);
        if (a === b && blocks.length === 1 && this.index.flat && !this.group && !this.dispatcher &&
            richTextBlock(blocks[0])) editedRow = a;
      } else if (type === "toggleNode" || type === "setBlockType") {
        const off = type === "toggleNode" && this.isActive(name,attrs);
        const target = off ? cmd.fallback : name;
        if (target === "heading" && this.levels && !this.levels.includes(attrs?.level ?? 1)) return false;
        if (!richTextBlock({type:target})) throw TypeError("Unknown textblock "+target);
        for (const row of rows) if (!row.atom && row.to >= from && row.from <= to)
          changes.set(row.node,richContainer(target,row.node.content ?? [],off ? null : attrs));
      } else if (type === "toggleMark" || type === "setMark" || type === "unsetMark") {
        const remove = type === "unsetMark" || (type === "toggleMark" && this.isActive(name,attrs));
        if (name === "link") {
          if (!remove && !richAllowed(attrs?.href,this.linkOptions ?? {})) return false;
          if (empty && !cmd.range && remove) {
            const range = this.getMarkRange(from,"link");
            if (range) return this.applyCommand({...cmd,range},commit);
          }
        }
        const alter = (marks=[]) => {
          const next = marks.filter(m => m.type !== name);
          if (!remove) next.push(attrs ? {type:name,attrs} : {type:name});
          return next;
        };
        if (empty) stored = alter(this.storedMarks ?? richMarksAt(a,from,this));
        else for (const row of rows) {
          if (row.atom || row.from >= to || row.to <= from || row.node.type === "codeBlock") continue;
          const nodes = richSlice(row,row.from,from);
          richSlice(row,from,to,nodes,n => n.type === "text" ? richTextNode(n.text,alter(n.marks)) : n);
          richSlice(row,to,row.to,nodes);
          changes.set(row.node,{...row.node,content:nodes});
        }
      } else throw TypeError("Unknown command "+type);
      if (!changes.size && !stored) return false;
      if (editedRow) {
        const content = doc.content.slice();
        content[editedRow.index] = changes.get(editedRow.node)[0];
        doc = {...doc,content};
      } else doc = richRewrite(doc,changes);
    }
    if (!commit) return true;
    if (cmd.updateSelection === false) selection = this.selection;
    if (this.trailing && !pop && doc !== this._doc && doc.content.at(-1)?.type !== "paragraph" && !cmd.meta?.skipTrailingNode) {
      doc = {...doc,content:doc.content.concat({type:"paragraph"})};
      prepared = null;
    }
    const changed = doc !== this._doc;
    if (changed && this.characterLimit != null) {
      prepared ??= richIndex(doc,this);
      const count = richCount(prepared,this.countOptions.mode ?? "textSize");
      if (count > this.characterLimit && count > this.characters()) return false;
    }
    const moved = selection.kind !== this.selection.kind || selection.anchor !== this.selection.anchor || selection.head !== this.selection.head;
    if (!cmd.strict && !changed && !moved && !stored && !this.storedMarks && !cmd.searchState && !cmd.suggestion && !cmd.meta && !cmd.scroll && type !== "limit") return true;
    const tr = {doc,selection,docChanged:changed,steps:cmd.steps,meta:cmd.meta,origin:cmd.origin ?? (cmd.typing ? "user" : type === "undo" || type === "redo" ? type : "api")};
    const entry = {tr,prepared,editedRow,moved,stored,pop,push,scroll:cmd.scroll,limit:cmd.limit,searchState:cmd.searchState,suggestion:cmd.suggestion};
    if (changed && this.depth && !pop && tr.meta?.addToHistory !== false)
      entry.change = richHistoryChange(this,cmd,from,to,selection.head);
    if (this.dispatcher && !cmd.bypass) {
      entry.before = this._doc;
      entry.json = JSON.stringify(richTransactionJSON(this,cmd,entry));
      return this.deferTransaction(entry);
    }
    return this.commit(entry);
  }
  deferTransaction(entry) {
    const json = JSON.parse(entry.json);
    json.id = ++richTransactionId;
    this.pending ??= new Map();
    this.pending.set(json.id,entry);
    if (this.pending.size > 32) this.pending.delete(this.pending.keys().next().value);
    try { this.dispatcher(json); }
    catch (err) { console.warn("RichEditor: dispatchTransaction threw",err); }
    return true;
  }
  commit({tr,prepared,editedRow,moved,stored,pop,push,scroll,limit,searchState,suggestion,change}) {
    const {doc,selection,docChanged:changed} = tr;
    if (this.disposed || this.plugins.some(p => p.filter?.(tr) === false)) return false;
    if (this.group) {
      if (tr.meta) this.group.meta = {...this.group.meta,...tr.meta};
      if (scroll) this.group.scroll = true;
    }
    if (tr.meta && Object.hasOwn(tr.meta,"closeHistory$")) this.lastChange = null;
    if (changed) {
      if (pop) {
        this.lastChange = null;
        const {span,patches} = pop.pop();
        if (patches) for (const {step,delta} of patches) richQueuePatch(pop.at(-1),step,delta);
        push.push({doc:this._doc,selection:this.selection,
          span:span && {from:span.from,to:span.end,end:span.to}});
      } else if (this.depth && tr.meta?.addToHistory !== false) {
        if (!this.past.length || !this.appending && !richSameGroup(this.lastChange,change,this.historyDelay)) {
          this.past.push({doc:this._doc,selection:this.selection,span:richHistorySpan(null,change)});
          if (this.past.length > this.depth) this.past.shift();
        } else {
          const frame = this.past.at(-1);
          if (frame.span) frame.span = richHistorySpan(frame.span,change);
        }
        this.lastChange = change;
        this.future.length = 0;
      } else {
        this.lastChange = null;
        if ((this.past.length || this.future.length) && tr.steps?.length === 1 &&
            tr.steps[0].stepType === "replace") {
          prepared ??= richIndex(doc,this);
          const delta = prepared.size-this.index.size;
          const step = JSON.parse(JSON.stringify(tr.steps[0]));
          richQueuePatch(this.past.at(-1),step,delta);
          richQueuePatch(this.future.at(-1),step,delta);
        }
      }
      if (!prepared && editedRow && editedRow.parent === this._doc)
        prepared = richUpdateRow(this.index,doc,editedRow);
      this._doc = doc;
      this.index = prepared ?? richIndex(doc,this);
    }
    if (limit !== undefined) this.characterLimit = limit;
    if (searchState) this.searchState = searchState;
    if (changed || searchState) this.searchCache = null;
    this.selection = selection;
    this.storedMarks = stored;
    tr.revision = ++this.revision;
    if (this.suggestions) richUpdateSuggestions(this,suggestion);
    if (this.listeners.get("transaction")?.size)
      this.emit("transaction",{...tr,meta:Object.keys(tr.meta ?? {})});
    if (tr.meta?.focus) this.focus();
    if (scroll) this.emit("reveal",selection.head);
    if (searchState || this.suggestions && !changed || (moved && !changed && this.searchState?.query.search)) this.emit("decorations");
    if (changed) this.emit("change",tr);
    if (moved) this.emit("selectionChange",tr);
    if (this.listeners.get("revision")?.size)
      Promise.resolve().then(() => this.emit("revision",{revision:tr.revision}));
    if (!this.appending) {
      this.appending = true;
      try {
        const applied = [tr];
        for (const p of this.plugins) if (p.append) {
          const next = p.append(applied,this.state);
          if (next && this.receiveTransaction(next,true)) applied.push(next);
        }
      } finally { this.appending = false; }
    }
    return true;
  }
}

// A mounted view maps TextKit offsets to document positions. The session
// owns undo and formatting, including changes with no textual difference.
function richOffset(index,pos) {
  const row = richRow((index.display ?? index).rows,pos);
  if (row?.table) return row.offset+Number(pos >= row.to);
  return row ? row.offset+Math.max(0,Math.min(row.text.length,pos-row.from)) : 0;
}
function richPos(index,offset) {
  const row = richRow((index.display ?? index).rows,offset,"offset");
  if (row?.table) return offset <= row.offset ? row.from : row.to;
  return row ? row.from+Math.max(0,Math.min(row.text.length,offset-row.offset)) : 0;
}
function richViewDecorations(session,buffer,styles,viewSizes,tableSizes) {
  const out = [];
  const range = (a,b) => ({start:buffer.position(a),end:buffer.position(b)});
  const display = session.index.display ?? session.index;
  for (const {node,parent,offset,atom,table} of display.rows) {
    if (table) {
      out.push({range:range(offset,offset+1),style:{__richSize:[1,tableSizes.get(node) ?? node.content.length*26+1]}});
      continue;
    }
    const base = {...styles.nodes?.[parent.type],...styles.nodes?.[node.type]};
    if (node.type === "heading") {
      const level = node.attrs?.level ?? 1;
      Object.assign(base,{fontWeight:"bold",fontSize:[0,28,24,21,18,16,14][level]},styles.nodes?.["heading[level="+level+"]"]);
    }
    if (node.type === "codeBlock") base.fontFamily ??= "Menlo";
    let at = offset;
    for (const child of atom ? [node] : node.content ?? []) {
      const end = at+richLength(child);
      const style = {...base};
      if (viewSizes && session.atomTypes.has(child.type))
        style.__richSize = viewSizes.get(display.atoms.get(at).key) ?? [16,16];
      for (const mark of child.marks ?? []) {
        if (mark.type === "bold") style.fontWeight = "bold";
        if (mark.type === "italic") style.fontStyle = "italic";
        if (mark.type === "code") style.fontFamily = "Menlo";
        if (mark.type === "strike") style.textDecorationLine = "line-through";
        if (mark.type === "link") { style.color = "#1466ca"; style.textDecorationLine = "underline"; }
        Object.assign(style,styles.marks?.[mark.type]);
      }
      if (Object.keys(style).length)
        out.push({range:range(at,end),style,fontSize:style.fontSize,fontFamily:style.fontFamily});
      at = end;
    }
  }
  if (session.suggestions) for (const {state,options} of session.suggestions.values()) {
    if (!state.active || !options.decorationClass) continue;
    const a = richOffset(session.index,state.range.from), b = richOffset(session.index,state.range.to);
    out.push({range:range(a,b),class:options.decorationClass+(state.query ? "" : " "+(options.decorationEmptyClass ?? ""))});
  }
  for (const hit of richMatches(session)) {
    const active = hit.from === session.selection.from && hit.to === session.selection.to;
    const cls = active ? session.searchOptions.activeMatchClass : session.searchOptions.matchClass;
    const at = richOffset(session.index,hit.from);
    out.push({range:range(at,at+hit.to-hit.from),class:cls ?? (active ? "bg-amber-400/70" : "bg-amber-400/30")});
  }
  for (const decorations of session.decorations.values()) for (const d of decorations) {
    if (d.kind !== "inline") continue;
    const a = richOffset(session.index,d.from), b = richOffset(session.index,d.to);
    if (a < b) out.push({range:range(a,b),class:d.attrs?.class,style:d.attrs?.style});
  }
  return out;
}

// Only the first line of a visible list item owns a marker. Keep the
// native editing string free of synthetic characters and selection offsets.
function richMarker(props,current,editable) {
  const box = createView(), task = current().task;
  const checked = () => !!current().item.attrs?.checked;
  bindProp(box,"style",() => {
    const {x,y,h} = current();
    const style = task ? props.styles?.taskCheckbox : null;
    const width = style?.width ?? (task ? 16 : 22), height = style?.height ?? (task ? 16 : h);
    return {alignItems:"center",justifyContent:"center",...style,position:"absolute",width,height,
      left:Math.max(0,x-width-(style?.marginRight ?? 3)),top:y+(style?.marginTop == null ? (h-height)/2 : 0)};
  });
  if (task) {
    bindProp(box,"__choice",() => checked() ? 29 : 28);
    bindProp(box,"class",() => project(props.classes?.taskCheckbox,"checked:",checked()));
    bindProp(box,"testID",() => (props.testID ?? "rich")+"-task-"+current().offset);
    bindProp(box,"accessibilityLabel",() => current().label);
    bindProp(box,"disabled",() => !editable());
    prop(box,"onPress",() => {
      if (editable()) current().toggle();
    });
    cond(box,() => checked() && !!(props.classes?.taskCheckmark || props.styles?.taskCheckmark),() => {
      const mark = createText("✓");
      bindProp(mark,"class",() => props.classes?.taskCheckmark);
      bindProp(mark,"style",() => ({fontSize:12,fontWeight:"bold",...props.styles?.taskCheckmark}));
      return mark;
    });
  } else {
    const label = createText("");
    bindText(label,() => current().label);
    bindProp(label,"style",() => props.styles?.[current().ordered ? "orderedMarker" : "bulletMarker"] ?? {});
    insert(box,label);
  }
  return box;
}

export class RichNodeViewProps {
  constructor(editor,extension,key,editable) {
    this.editor = editor;
    this.extension = {name:extension.name,options:extension.options ?? {}};
    this.key = key;
    this.editable = editable;
    this.data = signal(null);
    this.active = signal(false);
    this.refresh();
  }
  refresh() {
    const entry = this.editor.index.byKey.get(this.key);
    if (!entry) return;
    const {node,pos} = entry, selection = this.editor.selection;
    if (this.last !== node) {
      this.last = node;
      this.data.set({type:node.type,attrs:{...node.attrs},textContent:""});
    }
    this.active.set(selection.kind === "node" && selection.from === pos);
  }
  get node() { return this.data(); }
  get selected() { return this.active(); }
  getPos() {
    if (this.key && !this.editor.disposed) return this.editor.index.byKey.get(this.key)?.pos;
  }
  updateAttributes(attrs) {
    const pos = this.getPos();
    if (pos == null || !this.editable()) return;
    if (!attrs || typeof attrs !== "object" || Array.isArray(attrs))
      throw Error("updateAttributes takes an object of attributes");
    const schema = this.editor.atomTypes.get(this.extension.name).attrs;
    if (schema) for (const name of Object.keys(attrs)) {
      if (!Object.hasOwn(schema,name)) throw Error(this.extension.name+" has no attribute "+name);
    }
    this.editor.run({type:"attributes",pos,attrs});
  }
  deleteNode() {
    const pos = this.getPos();
    if (pos != null && this.editable()) this.editor.run({type:"deleteAtom",pos});
  }
}

for (const handle of [RichNodeViewProps,RichEditorPlugin,RichSchema,ToastManager]) disposableHandle(handle);
Object.defineProperty(RichEditorSession.prototype,Symbol.dispose,{value:RichEditorSession.prototype.dispose});

const richHost = Symbol("richHost");
export function RichEditor(props) {
  const session = props.editor ?? new RichEditorSession(props,true);
  // A view can be read-only without locking other views of the same session.
  const editable = () => session.isEditable && props.editable !== false && !props.disabled;
  cleanup(() => { session.composing = false; });
  const revision = signal(0), menu = signal(null);
  const layer = "contentLayer" in props ? signal({}) : null;
  const contentStyle = () => props.styles?.content ?? {};
  const inCode = "autoCorrect" in props || "autoCapitalize" in props ? signal(false) : null;
  const typing = {
    get autoCorrect() { return !!props.autoCorrect && !inCode?.(); },
    get autoCapitalize() { return inCode?.() ? "none" : props.autoCapitalize ?? "none"; },
    get inputAccessoryViewID() { return props.inputAccessoryViewID; },
    // macOS does not attach an iOS software keyboard accessory.
    inputAccessoryView:null
  };
  const parent = createView(), markers = signal([]), hasLists = signal(session.index.hasLists);
  for (const key of ["testID","onFileDragEnter","onFileDragLeave","onFileDrop","onLayout"]) forward(parent,props,key);
  const intrinsic = signal(0);
  let extent;
  const rowHeight = () => contentStyle().lineHeight ?? props.styles?.nodes?.paragraph?.lineHeight ??
    (contentStyle().fontSize ?? 14)*1.2;
  bindProp(parent,"style",() => {
    const style = flattenStyle(props.style) ?? {};
    const auto = style.height == null && style.flex == null && style.flexGrow == null;
    return {position:"relative",overflow:"hidden",...style,...(auto ? {height:intrinsic() || rowHeight()} : {})};
  });
  const factories = new Map(), mounted = new Map();
  for (const extension of session.extensions) {
    const render = extension.addNodeView?.();
    if (render) factories.set(extension.name,{extension,render});
  }
  const views = signal([]), viewSizes = factories.size ? new WeakMap() : null;
  const tableSizes = session.tableOptions && new WeakMap();
  const tables = tableSizes && signal([]), selection = tableSizes && signal(session.selection);
  const displayed = () => session.index.display ?? session.index;
  function updateViews() {
    const display = displayed();
    if (tables) {
      const visible = [];
      if (display.tables) for (const line of session.fragments ?? []) {
        const table = display.tables.get(line[2]);
        if (table) visible.push({...table,y:line[0]-scrollY,scrollY});
      }
      if (visible.length || tables.peek().length) tables.set(visible);
    }
    const lookup = display.atoms;
    if (!viewSizes || (!lookup.size && !views.peek().length)) return;
    const visible = [], seen = new Set();
    for (const line of session.fragments ?? []) {
      for (let i=3; i<line.length; i+=2) {
        const item = lookup.get(line[i+1]);
        if (!item || !factories.has(item.node.type) || seen.has(item.key)) continue;
        seen.add(item.key);
        visible.push({key:item.key,type:item.node.type,x:line[i]-scrollX,y:line[0]-scrollY});
      }
    }
    views.set(visible);
  }
  let scrollX = 0, scrollY = 0, layoutText;
  function updateMarkers() {
    const index = session.index;
    if (!index.hasLists && !markers.peek().length) return;
    const visible = [];
    for (const line of session.fragments ?? []) {
      const row = richRow(displayed().rows,line[2],"offset");
      if (!row || row.table || row.index || row.offset !== line[2]) continue;
      const item = row.parent, task = item.type === "taskItem";
      if (!task && item.type !== "listItem") continue;
      const ordered = row.list.type === "orderedList";
      const label = task ? row.text : ordered ? ((row.list.attrs?.start ?? 1)+row.ordinal)+"." : "•";
      visible.push({offset:row.offset,item,task,ordered,label,x:line[3]-scrollX,y:line[0]-scrollY,h:line[1]-line[0],
        toggle:() => session.run({type:"toggleTask",item})});
    }
    markers.set(visible);
  }
  let host, editorRef, applying = false, alive = true;
  function positionMenu() {
    if (!("bubbleMenu" in props)) return;
    const rect = session.selectionRect();
    menu.set(rect && {x:rect.x-scrollX,y:rect.y-scrollY,width:rect.width,height:rect.height});
  }
  const invalidate = () => revision.set(revision.peek()+1);
  function sync(tr) {
    if (!alive || !host) return;
    applying = true;
    try {
      const {index,selection:s} = session;
      inCode?.set(richRow(index.rows,s.from)?.node.type === "codeBlock");
      selection?.set(s);
      if (tr.docChanged) host.setValue(displayed().text);
      const a = richOffset(index,s.anchor), h = richOffset(index,s.head);
      const p = host.primary();
      // TextKit sees one attachment for the entire table. Revealing it
      // on a cell press can scroll the pressed grip out from under the pointer.
      if (a !== p[0] || h !== p[1]) host.select([[a,h]],s.type === "cell" ? "preserveScroll" : "reveal");
      if (tr.docChanged) {
        hasLists.set(index.hasLists);
        invalidate();
        updateMarkers();
        // Offsets from the old TextKit layout are invalid after typing.
        if (layoutText === displayed().text || !index.atoms.size) updateViews();
      }
      for (const props of mounted.values()) if (!droppedHandles.has(props)) props.refresh();
      positionMenu();
    } finally { applying = false; }
  }
  // AppKit commits a range. A soft keyboard reports cumulative sink
  // values. Publish the end transition after applying the held edit on
  // either path, even when the session's revision did not change.
  let held, sinkText = "";
  function sinkChange(text) {
    if (session.composing) { held = () => sinkChange(text); return; }
    if (text === sinkText || props.disabled) return;
    let prefix = 0;
    while (prefix < text.length && text[prefix] === sinkText[prefix]) ++prefix;
    if (prefix && /[\ud800-\udbff]/.test(text[prefix-1])) --prefix;
    const removed = sinkText.length-prefix, inserted = text.slice(prefix);
    sinkText = text;
    if (!editable()) {
      if (inserted) adapter.readonlyInput();
      return;
    }
    const {from,to} = session.selection, row = richRow(session.index.rows,from);
    if (row) session.run({...insertText(inserted),range:richSelection(Math.max(row.from,from-removed),to),typing:true});
  }
  const adapter = {
    get autoCorrect() { return typing.autoCorrect; },
    attach(api) { host = api; },
    geometry(fragments,x,y,width,page) {
      session.placement = {width,page};
      layoutText = displayed().text;
      session.fragments = fragments;
      scrollX = x;
      scrollY = y;
      positionMenu();
      updateMarkers();
      updateViews();
    },
    history(cmd) {
      if (editable()) session.run(cmd === "undo" ? undo() : redo());
    },
    composing(value) {
      if (value === session.composing) return;
      session.composing = value;
      if (!value && held) {
        const apply = held;
        held = null;
        apply();
      }
      if (alive) props.onCompositionChange?.({composing:value});
    },
    readonlyInput() { props.onReadonlyInput?.(); },
    get pasteMaxSize() {
      const n = props.pasteMaxSize;
      return n >= 0 && n <= Number.MAX_SAFE_INTEGER ? Math.floor(n) : -1;
    },
    get pasteFiles() { return editable() ? props.onPasteFiles : undefined; },
    receivePaste(paste) {
      if (!alive || !editable()) return;
      if (paste.html) session.pasteHTML(paste.html);
      else if (paste.text) session.pasteText(paste.text);
    },
    paste(text) { return editable() && session.pasteText(text); },
    edited(changes,pasting) {
      if (applying) return;
      if (session.composing) {
        held = () => adapter.edited(changes,pasting);
        return;
      }
      const [a,b,text] = changes[0];
      const range = richSelection(richPos(session.index,a),richPos(session.index,b));
      if (pasting && changes.length === 1) {
        if (session.selection.from !== range.from || session.selection.to !== range.to)
          session.run(setTextSelection(range.from,range.to));
        session.pasteText(text);
        if (host.buffer.value !== displayed().text) sync({docChanged:true});
        return;
      }
      if (changes.length !== 1 || !session.run({...insertText(text),range,typing:true}))
        sync({docChanged:true});
    },
    select(a,b) {
      if (applying || session.composing) return;
      const s = session.selection, i = session.index;
      const anchor = richPos(i,a), head = richPos(i,b);
      if (anchor !== s.anchor || head !== s.head) session.run(setTextSelection(anchor,head));
    }
  };
  function scrollToPosition(pos,options) {
    const at = richOffset(session.index,pos);
    host.send({reveal:at,center:options?.block === "center",start:options?.block === "start"});
  }
  async function setDocJson(value) {
    if (!alive) throw Error("setDocJson: unmounted editor");
    let doc;
    try {
      const schema = richViewSchema(session);
      doc = schema.check(JSON.parse(JSON.stringify(value)));
      session.prepareNodes(doc);
    } catch (e) { throw Error("setDocJson: "+e.message); }
    if (!session.run({type:"document",doc,replaceAll:true})) throw Error("setDocJson: transaction rejected");
    held = null;
    sinkText = "";
  }
  const editor = Editor({
    [richHost]:adapter,
    get accessibilityLabel() {return props.accessibilityLabel;},
    autoFocus:props.autoFocus && editable(),
    get readOnly() {return !editable();},
    get disabled() {return props.disabled;},
    defaultValue:displayed().text, lineNumbers:false, indentGuides:false, activeLine:false, folding:false,
    autoIndent:false, autoClose:false, softWrap:true, scrollBeyondLastLine:false,
    get fontSize() {return contentStyle().fontSize;},
    get fontFamily() {return contentStyle().fontFamily;},
    get lineHeight() {return rowHeight();},
    get style() {
      const c = contentStyle();
      return {flex:1,color:c.color,paddingHorizontal:c.paddingHorizontal ?? c.paddingLeft ?? c.padding ?? (hasLists() ? 26 : undefined),
        paddingVertical:c.paddingVertical ?? c.paddingTop ?? c.padding};
    },
    get decorations() {
      revision();
      return richViewDecorations(session,host.buffer,props.styles ?? {},viewSizes,tableSizes);
    },
    onFocus:e => { props.onFocus?.(e); Promise.resolve().then(() => session.emit("focus",e)); },
    onBlur:e => { props.onBlur?.(e); Promise.resolve().then(() => session.emit("blur",e)); },
    onScroll:e => {
      const size = e.contentSize;
      if (size.width !== extent?.width || size.height !== extent?.height) {
        extent = size;
        // Retain fractional line struts until the outer frame snaps both
        // edges. Preserve TextKit's extent for wrapped or decorated rows.
        const count = displayed().rows.length;
        const line = rowHeight();
        intrinsic.set(count*Math.ceil(line) === size.height ? count*line : size.height);
        props.onContentSizeChange?.({contentSize:size});
      }
      layer?.set({left:-e.offset.x,top:-e.offset.y,width:Math.max(e.size.width,size.width),height:Math.max(e.size.height,size.height)});
      if (alive) props.onScroll?.(e);
    },
    ref:node => {
      editorRef = node;
      if (!node || !props.ref) return;
      publishRef(props.ref,Object.assign(node,{
        scrollToPosition, setDocJson,
        docJson:async () => session.getJSON(),
        stateJson:async () => {
          const {type,anchor,head,anchorCell,headCell} = session.selection;
          const selection = type === "all" ? {type} : type === "node" ? {type,anchor} :
            type === "cell" ? {type,anchor:anchorCell,head:headCell} : {type,anchor,head};
          const state = {doc:session.getJSON(),selection};
          if (session.storedMarks) state.storedMarks = JSON.parse(JSON.stringify(session.storedMarks));
          return state;
        },
        selection:async () => {
          const {kind,anchor,head,from,to,empty} = session.selection;
          return {kind,anchor,head,from,to,empty};
        },
        setSelection:(a,h=a) => { if (alive) session.run(setTextSelection(a,h)); },
        insertText:text => {
          if (typeof text !== "string") throw TypeError("Expected text");
          if (alive && editable() && text) session.run({...insertText(text),typing:true});
        }
      }));
    }
  });
  hostControl(editor,typing,{
    onCompositionChange:({composing})=>adapter.composing(composing),
    onChange:({text})=>sinkChange(text)
  });
  richShortcuts(editor,session,editable);
  insert(parent,editor);
  if (tables) each(parent,tables,t=>t.node,current=>richTableView(current,session,props,(node,height)=>{
    if (tableSizes.get(node) === height) return;
    tableSizes.set(node,height);
    invalidate();
  },selection,editable),true);
  if (viewSizes) each(parent,views,item => item.key.id,current => {
    const {key,type} = current(), box = createView();
    const {extension,render} = factories.get(type);
    const view = new RichNodeViewProps(session,extension,key,editable);
    mounted.set(key,view);
    cleanup(() => { mounted.delete(key); if (!droppedHandles.has(view)) view.key = null; });
    bindProp(box,"style",() => ({position:"absolute",left:current().x,top:current().y}));
    prop(box,"onLayout",({bounds:{size}}) => {
      const w = Math.ceil(size.width), h = Math.ceil(size.height), old = viewSizes.get(key);
      if (w > 0 && h > 0 && (old?.[0] !== w || old?.[1] !== h)) {
        viewSizes.set(key,[w,h]);
        invalidate();
      }
    });
    insert(box,render(view));
    return box;
  },true);
  each(parent,markers,m => (m.task ? "t" : "m")+m.offset,current => richMarker(props,current,editable),true);
  if (layer) {
    const box = createView();
    bindProp(box,"style",()=>({position:"absolute",pointerEvents:"box-none",...layer()}));
    editorChild(box,()=>props.contentLayer);
    insert(parent,box);
  }
  if ("bubbleMenu" in props) {
    const box = createView(), measured = signal({width:0,height:0});
    prop(box,"onLayout",e=>{
      const size = e.bounds.size, old = measured.peek();
      if (size.width !== old.width || size.height !== old.height) measured.set(size);
    });
    bindProp(box,"style",()=>{
      const b = menu() ?? {x:0,y:0,width:0,height:0}, size = measured();
      const placement = props.bubbleMenuPlacement ?? "top", gap = props.bubbleMenuOffset ?? 4;
      let x = b.x+(b.width-size.width)/2, y = b.y+(b.height-size.height)/2;
      if (placement === "left") x = b.x-size.width-gap;
      else if (placement === "right") x = b.x+b.width+gap;
      else if (placement === "bottom" || b.y < size.height+gap) y = b.y+b.height+gap;
      else y = b.y-size.height-gap;
      return {position:"absolute",left:Math.max(0,x),top:Math.max(0,y)};
    });
    editorChild(box,()=>props.bubbleMenu);
    insert(parent,box);
  }
  cleanup(session.on("transaction",sync));
  cleanup(session.on("decorations",invalidate));
  cleanup(session.on("requestFocus",() => editorRef?.focus()));
  cleanup(session.on("requestBlur",() => editorRef?.blur()));
  cleanup(session.on("reveal",pos => scrollToPosition(pos)));
  cleanup(session.on("change",change => props.onChange?.({change})));
  cleanup(session.on("selectionChange",tr => props.onSelectionChange?.({selection:tr.selection})));
  cleanup(() => {
    alive = false;
    held = null;
    session.placement = session.drag = session.fragments = null;
    if (!props.editor) session.dispose();
  });
  sync({docChanged:false});
  return parent;
}
