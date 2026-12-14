export const first = commands => ({type:"first",commands});
export const selectAll = () => ({type:"selectAll"});
export const wrapIn = (name,attrs) => ({type:"wrapIn",name,attrs});
export const wrapInList = (name,attrs) => ({type:"wrapInList",name,attrs});
export const lift = () => ({type:"lift"});
export const liftListItem = name => ({type:"liftListItem",name});
export const splitListItem = name => ({type:"splitListItem",name});
export const sinkListItem = name => ({type:"sinkListItem",name});


export const focus = position => ({type:"focus",position,meta:{focus:true},scroll:true});
export const scrollIntoView = () => ({type:"scrollIntoView",scroll:true});
export const setMeta = (key,value) => ({type:"setMeta",meta:{[key]:value}});
export const extendMarkRange = (name,attrs) => ({type:"extendMarkRange",name,attrs});
export const unsetAllMarks = () => ({type:"unsetAllMarks"});
export const updateAttributes = (name,attrs) => ({type:"updateAttributes",name,attrs});
export const resetAttributes = (name,attrs) => ({type:"resetAttributes",name,attrs});

// Visit selected blocks and inline runs only. Reuse untouched text and
// container nodes so embedded views survive a mark or attribute change.
let defaultRichAttrs;
function richAttributeEdit(session,{type,name,attrs}) {
  const {rows,containers} = session.index, {from,to,empty} = session.selection;
  const clear = type === "unsetAllMarks", reset = type === "resetAttributes";
  const changes = new Map();
  function modify(item, mark) {
    const updated = {...item.attrs};
    const specs = (session.schema ?? (defaultRichAttrs ??= starterSchema())).spec;
    const schema = (mark ? specs.marks : specs.nodes)?.[name]?.attrs;
    if (reset) {
      for (const k of Array.isArray(attrs) ? attrs : [attrs]) {
        const field = schema?.[k];
        if (field && !Object.hasOwn(field,"default")) return item;
        if (field) updated[k] = field.default;
        else delete updated[k];
      }
    } else {
      for (const [k,value] of Object.entries(attrs)) if (!schema || Object.hasOwn(schema,k)) updated[k] = value;
    }
    return {...item,attrs:updated};
  }
  for (const row of rows) {
    if (row.from > to) break;
    if (row.to < from) continue;
    if (!clear) {
      let target = row.node;
      while (target && target !== session._doc) {
        if (target.type === name && !changes.has(target)) changes.set(target,modify(target,false));
        target = containers.get(target)?.parent;
      }
    }
    if (row.atom || (empty && !reset) || row.from >= to || row.to <= from) continue;
    let changed = false;
    const nodes = richSlice(row,row.from,from);
    richSlice(row,from,to,nodes,node => {
      if (!node.marks?.length) return node;
      if (clear) {
        changed = true;
        const copy = {...node};
        delete copy.marks;
        return copy;
      }
      if (!node.marks.some(m => m.type === name)) return node;
      changed = true;
      return {...node,marks:node.marks.map(m => m.type === name ? modify(m,true) : m)};
    });
    if (changed) {
      richSlice(row,to,row.to,nodes);
      changes.set(row.node,{...row.node,content:nodes});
    }
  }
  return changes.size ? richRewrite(session._doc,changes) : clear ? session._doc : null;
}


export const deleteNode = name => ({type:"deleteNode",name});
export const deleteCurrentNode = () => ({type:"deleteCurrentNode"});
export const deleteRange = range => ({type:"deleteRange",range});
export const cut = (range,targetPos) => ({type:"cut",range,targetPos});

// Retain mark runs and embedded node identities. All positions refer to
// the pre-edit tree, so a move can share the same rewrite and history step.
function richRangeEdit(session,cmd) {
  const {containers,rows,size} = session.index, selection = session.selection;
  const moving = cmd.type === "cut", target = cmd.targetPos;
  let {from,to} = cmd.range ?? selection;
  const valid = pos => Number.isInteger(pos) && pos >= 0 && pos <= size;
  if (!valid(from) || !valid(to) || from > to || (moving && !valid(target))) return null;
  if (cmd.type === "deleteNode" || cmd.type === "deleteCurrentNode") {
    let node = session.position(selection.anchor).parent;
    if (cmd.type === "deleteCurrentNode") {
      if (node.content?.length) return null;
    } else {
      while (node && node.type !== cmd.name) node = containers.get(node)?.parent;
    }
    if (!containers.has(node)) return null;
    ({pos:from,end:to} = containers.get(node));
    ++to;
  }
  if (from === to) return {doc:session._doc,selection};
  const map = p => p <= from ? p : p < to ? from : p-(to-from);
  const changes = new Map();
  const a = richRow(rows,from), b = richRow(rows,to);
  if (a && b && !a.atom && !b.atom && a.from <= from && from <= a.to && b.from <= to && to <= b.to) {
    if (!moving && (a.parent !== b.parent || a !== b && from === a.from && to === b.from))
      return richFitRange(session,a,b,from,to);
    if (a.parent !== b.parent) return null;
    const left = richSlice(a,a.from,from), right = richSlice(b,to,b.to);
    for (let i=a.index+1; i<=b.index; ++i) changes.set(a.parent.content[i],[]);
    if (moving) {
      if (target >= from && target <= to)
        return {doc:session._doc,selection:richSelection(Math.max(0,from-1))};
      const dest = richRow(rows,target);
      if (!dest || dest.atom || target < dest.from || target > dest.to) return null;
      const start = dest === b ? a : dest;
      const head = dest === b && target > to ? richSlice(b,to,target,left) : richSlice(dest,dest.from,target);
      const tail = dest === a && target < from ? richSlice(a,target,from) : richSlice(dest,target,dest.to);
      if (dest === a && target < from) for (const n of right) richAppend(tail,n);
      richSlice(a,from,to,head);
      const moved = [{...start.node,content:head}];
      if (a !== b) {
        for (let i=a.index+1; i<b.index; ++i) moved.push(a.parent.content[i]);
        moved.push({...b.node,content:richSlice(b,from,to)});
      }
      for (const n of tail) richAppend(moved.at(-1).content,n);
      changes.set(start.node,moved);
    }
    if (!changes.has(a.node)) {
      for (const n of right) richAppend(left,n);
      changes.set(a.node,{...a.node,content:left});
    }
  } else {
    const start = session.position(from), end = session.position(to);
    if (start.parent !== end.parent || start.at !== from || end.at !== to || richTextBlock(start.parent)) return null;
    const parent = start.parent;
    const children = parent.content.slice();
    const slice = children.splice(start.index,end.index-start.index);
    if (moving) {
      const dest = session.position(target);
      if (dest.parent !== parent || dest.at !== target) return null;
      const index = dest.index > end.index ? dest.index-slice.length : Math.min(start.index,dest.index);
      children.splice(index,0,...slice);
    }
    if (!children.length) {
      const empty = {type:"paragraph"};
      if (parent.type === "taskList") children.push(richContainer("taskItem",[empty],{checked:false}));
      else if (parent.type === "bulletList" || parent.type === "orderedList")
        children.push(richContainer("listItem",[empty]));
      else children.push(empty);
    }
    changes.set(parent,{...parent,content:children});
  }
  const doc = richRewrite(session._doc,changes);
  const prepared = richIndex(doc,session);
  function nearest(pos) {
    const lines = prepared.rows;
    if (!lines.length) return 0;
    const row = richRow(lines,pos);
    if (pos <= row.to) return Math.max(row.from,pos);
    const next = lines[lines.indexOf(row)+1];
    return next?.from ?? row.to;
  }
  const after = moving ? richSelection(Math.max(0,map(target)-1)) :
    richSelection(nearest(map(selection.anchor)),nearest(map(selection.head)));
  return {doc,selection:after,prepared};
}


export const clearNodes = () => ({type:"clearNodes"});
export const setNode = (name,attrs) => ({type:"setNode",name,attrs});
export const toggleWrap = (name,attrs) => ({type:"toggleWrap",name,attrs});
export const toggleList = (listName,itemName,keepMarks=false,attrs) =>
  ({type:"toggleList",name:listName,itemName,keepMarks,attrs});
export const joinItemBackward = () => ({type:"joinItemBackward"});
export const joinItemForward = () => ({type:"joinItemForward"});

function richBlockEdit(session,cmd) {
  const {type,name,attrs,itemName} = cmd;
  const {rows,containers} = session.index;
  const {from,to,anchor,head} = session.selection;
  if (!rows.length) return null;
  const a = richRow(rows,from), b = richRow(rows,to);
  const isList = n => ["taskList","orderedList","bulletList"].includes(n?.type);
  const replace = (oldNode,newNode) => richRewrite(session._doc,new Map([[oldNode,newNode]]));
  if (type === "toggleWrap") {
    if (session.isActive(name,attrs)) return richStructural(session,{type:"lift"});
    return richStructural(session,wrapIn(name,attrs));
  }
  if (type === "joinItemBackward" || type === "joinItemForward") {
    const list = a.list;
    if (!isList(list) || list !== b.list) return null;
    const index = a.ordinal - Number(type === "joinItemBackward");
    if (index < 0 || index+1 >= list.content.length) return null;
    const items = list.content.slice();
    const left = items[index], right = items[index+1];
    const last = left.content.at(-1), first = right.content[0];
    if (!richTextBlock(last) || !richTextBlock(first)) return null;
    const merged = [...(last.content ?? [])];
    for (const child of first.content ?? []) richAppend(merged,child);
    const content = [...left.content.slice(0,-1),{...last,content:merged},...right.content.slice(1)];
    items.splice(index,2,{...left,content});
    // Joining two levels removes the end and start tokens of both pairs.
    const at = containers.get(last).end;
    const map = p => p <= at ? p : Math.max(at,p-4);
    return {doc:replace(list,{...list,content:items}),selection:richSelection(map(anchor),map(head))};
  }
  let doc;
  if (type === "toggleList") {
    if (!isList({type:name})) return null;
    if (itemName !== (name === "taskList" ? "taskItem" : "listItem")) return null;
    let parent, start, end, list;
    // Find the list containing both endpoints. Conversions start at the
    // outermost list even when the caret is inside a nested item.
    let current, root;
    for (let node = a.list; isList(node);) {
      const entry = containers.get(node);
      if (entry.end >= b.to) current ??= node;
      root = node;
      node = containers.get(entry.parent)?.parent;
    }
    if (current) {
      if (current.type === name) {
        const range = session.selection.type === "all" ? richSelection(a.from,b.to) : session.selection;
        return richStructural(session,liftListItem(itemName),range);
      }
      function convert(old) {
        return richContainer(name,old.content.map(item => richContainer(itemName,
          item.content.map(n => isList(n) ? convert(n) : n),
          itemName === "taskItem" ? {checked:item.attrs?.checked ?? false} : undefined)),attrs);
      }
      list = convert(root);
      parent = containers.get(root).parent;
      start = end = parent.content.indexOf(root);
    } else {
      if (a.parent !== b.parent || a.atom || b.atom) return null;
      parent = a.parent;
      start = a.index;
      end = b.index;
      if (parent.content.slice(start,end+1).some(n => !richTextBlock(n))) return null;
      const items = parent.content.slice(start,end+1).map(node => richContainer(itemName,
        [node.type === "paragraph" ? node : richContainer("paragraph",node.content ?? [])],
        itemName === "taskItem" ? {checked:false} : undefined));
      list = richContainer(name,items,attrs);
    }
    const children = parent.content.slice();
    if (children[start-1]?.type === name) {
      const prev = children[--start];
      list = {...prev,content:prev.content.concat(list.content)};
    }
    if (children[end+1]?.type === name) list = {...list,content:list.content.concat(children[++end].content)};
    children.splice(start,end-start+1,list);
    doc = replace(parent,{...parent,content:children});
  } else {
    const clear = type === "clearNodes";
    const target = clear ? "paragraph" : name;
    if (!richTextBlock({type:target}) ||
        (target === "heading" && session.levels && !session.levels.includes(attrs?.level ?? 1))) return null;
    const selected = new Set();
    for (const row of rows) {
      if (row.from > to) break;
      if (!row.atom && row.to >= from) selected.add(row.node);
    }
    if (!selected.size) return null;
    // Split wrappers around the edited blocks, leaving unselected siblings
    // and isolating containers (tables, details, custom nodes) in place.
    if (target === "codeBlock") {
      for (const node of selected)
        if (node.content?.some(n => n.type !== "text" && n.type !== "hardBreak")) return null;
    }
    function visit(node) {
      if (selected.has(node)) {
        const props = {...(node.attrs?.textAlign ? {textAlign:node.attrs.textAlign} : {}),...attrs};
        if (target === "heading") props.level ??= 1;
        const text = target === "codeBlock" ? (node.content ?? []).map(n => richTextNode(n.type === "hardBreak" ? "\n" : n.text)) : node.content ?? [];
        return [{node:richContainer(target,text,Object.keys(props).length ? props : undefined),out:true}];
      }
      const entry = containers.get(node);
      if (!entry || entry.end < from || entry.pos > to || richTextBlock(node)) return [{node}];
      const wrapper = isList(node) || node.type === "listItem" || node.type === "taskItem" ||
        (clear && node.type === "blockquote");
      const parts = node.content.flatMap(visit);
      if (parts.length === node.content.length && !parts.some((p,i) => p.out || p.node !== node.content[i])) return [{node}];
      const result = [];
      let group = [];
      function flush() {
        if (group.length) result.push({node:{...node,content:group}});
        group = [];
      }
      for (const part of parts) {
        if (wrapper && part.out) { flush(); result.push(part); }
        else group.push(part.node);
      }
      flush();
      return result;
    }
    const content = session._doc.content.flatMap(visit).map(p => p.node);
    doc = {...session._doc,content};
  }
  // Reshaping wrappers changes positions but retains textblock order.
  const prepared = richIndex(doc,session);
  if (prepared.rows.length !== rows.length) return null;
  function map(pos) {
    const row = richRow(rows,pos), next = prepared.rows[rows.indexOf(row)];
    return Math.min(next.to,next.from+Math.max(0,pos-row.from));
  }
  return {doc,prepared,selection:richSelection(map(anchor),map(head))};
}

function richStructural(session,{type,name,attrs},selection=session.selection) {
  const {rows,containers} = session.index;
  const {from,to,anchor,head} = selection;
  const a = richRow(rows,from), b = richRow(rows,to);
  if (!a || a.atom || b.atom || from < a.from || to > b.to) return null;
  const replace = (node,items,selection) => ({
    doc:richRewrite(session._doc,new Map([[node,items]])),selection
  });
  const shift = (d,extra=0) => richSelection(anchor+d+(anchor>head ? extra : 0),head+d+(head>anchor ? extra : 0));
  const {parent} = a;
  if (type === "wrapIn" || type === "wrapInList") {
    if (parent !== b.parent) return null;
    const list = type === "wrapInList";
    let content = parent.content.slice(a.index,b.index+1);
    if (list) content = content.map(node => name === "taskList" ?
      richContainer("taskItem",[node],{checked:false}) : richContainer("listItem",[node]));
    const copy = parent.content.slice();
    copy.splice(a.index,content.length,richContainer(name,content,attrs));
    return replace(parent,{...parent,content:copy},list ? shift(2,2*(b.index-a.index)) : shift(1));
  }
  // Split the old container around a lifted range. Keep untouched siblings
  // and their node-view identities, including any nested lists.
  const liftRange = (node,start,end,blocks,levels) => {
    if (!containers.has(node)) return null;
    const out = [];
    if (start) out.push({...node,content:node.content.slice(0,start)});
    out.push(...blocks);
    if (end+1 < node.content.length) out.push({...node,content:node.content.slice(end+1)});
    return replace(node,out,shift((start ? 2 : 0)-levels,-2*(end-start)*(levels-1)));
  };
  if (type === "lift" && !["listItem","taskItem"].includes(parent.type)) {
    if (parent !== b.parent || parent.type !== "blockquote") return null;
    return liftRange(parent,a.index,b.index,parent.content.slice(a.index,b.index+1),1);
  }
  const {list,ordinal} = a;
  if (!list || list !== b.list || (name && parent.type !== name)) return null;
  const items = list.content.slice();
  if (type === "splitListItem") {
    if (parent !== b.parent || a !== b) return null;
    const left = {...a.node,content:richSlice(a,a.from,from)};
    const right = richContainer(to === b.to ? "paragraph" : b.node.type,richSlice(b,to,b.to),to === b.to ? null : b.node.attrs);
    const before = {...parent,content:[...parent.content.slice(0,a.index),left]};
    const after = {...parent,content:[right,...parent.content.slice(b.index+1)]};
    if (parent.type === "taskItem") after.attrs = {...parent.attrs,checked:false};
    return replace(parent,[before,after],richSelection(from+4));
  }
  const range = items.slice(ordinal,b.ordinal+1);
  if (type === "sinkListItem") {
    if (!ordinal) return null;
    const prev = items[ordinal-1], content = prev.content.slice(), tail = content.at(-1);
    const nested = tail?.type === list.type;
    if (nested) content[content.length-1] = {...tail,content:tail.content.concat(range)};
    else content.push({...list,content:range});
    items.splice(ordinal-1,1+range.length,{...prev,content});
    return replace(list,{...list,content:items},shift(nested ? -2 : 0));
  }
  const outer = containers.get(list)?.parent;
  if (outer?.type === parent.type) {
    const children = outer.content.slice(0,outer.content.indexOf(list));
    if (ordinal) children.push({...list,content:items.slice(0,ordinal)});
    if (b.ordinal+1 < items.length) {
      const tail = range.at(-1);
      range[range.length-1] = {...tail,content:[...tail.content,{...list,content:items.slice(b.ordinal+1)}]};
    }
    return replace(outer,[{...outer,content:children},...range],shift(ordinal ? 2 : 0));
  }
  return liftRange(list,ordinal,b.ordinal,range.flatMap(i=>i.content),2);
}

const richPlugin = (key,options={}) => Object.assign(new RichEditorPlugin(key),{options});
const richKeymap = bindings => richPlugin("keymap",{bindings});
export {richKeymap as keymap};
export const baseKeymap = () => richPlugin("baseKeymap",{bindings:{"Mod-a":selectAll()}});
export const starterKeymap = () => richPlugin("starterKeymap",{bindings:{
  "Mod-b":toggleMark("bold"),"Mod-i":toggleMark("italic"),"Mod-u":toggleMark("underline"),
  "Mod-e":toggleMark("code"),"Mod-Shift-s":toggleMark("strike"),"Mod-a":selectAll(),
  "Mod-z":undo(),"Mod-Shift-z":redo()
}});
export const starterKit = () => richPlugin("starterKit",starterKeymap().options);
export const inputRules = rules => richPlugin("inputRules",{rules});
export const textRule = (pattern,replacement) => ({rule:"text",pattern,replacement});
export const markRule = (pattern,name,attrs) => ({rule:"mark",pattern,name,attrs});
export const wrappingRule = (pattern,name,attrs) => ({rule:"wrapping",pattern,name,attrs});
export const textblockRule = (pattern,name,attrs) => ({rule:"textblock",pattern,name,attrs});
export const markdownRules = () => [
  wrappingRule("^>\\s$","blockquote"),wrappingRule("^[-*+]\\s$","bulletList"),
  wrappingRule("^1\\.\\s$","orderedList"),
  ...Array.from({length:6},(_,i)=>textblockRule("^#{"+(i+1)+"}\\s$","heading",{level:i+1})),
  textblockRule("^\x60\x60\x60$","codeBlock"),markRule("\\*\\*([^*]+)\\*\\*$","bold"),
  markRule("~~([^~]+)~~$","strike"),markRule("\x60([^\x60]+)\x60$","code"),markRule("\\*([^*]+)\\*$","italic")
];
export const typographyRules = () => [
  textRule('(^|[\\s(])"$',"$1“"),textRule('"$',"”"),textRule("(^|[\\s(])'$","$1‘"),textRule("'$","’"),
  textRule("\\.\\.\\.$","…"),textRule("--$","—")
];
function richTransform(block,tail,rules) {
  for (const {pattern,rule,name,attrs,replacement} of rules) {
    const match = pattern.exec(tail.text);
    if (!match || match.index+match[0].length !== tail.text.length) continue;
    if (rule === "text" || rule === "mark") {
      const prefix = tail.text.slice(0,match.index);
      const s = rule === "text" ? tail.text.replace(pattern,replacement).slice(prefix.length) : match.at(-1);
      block.content.pop();
      richAppend(block.content,richTextNode(prefix));
      richAppend(block.content,richTextNode(s,rule === "text" ? null : [{type:name,...(attrs && {attrs})}]));
      return {block,delta:s.length-match[0].length};
    }
    if (block.type !== "paragraph" || block.content.length !== 1 || match.index) continue;
    const list = name === "bulletList" || name === "orderedList";
    const content = rule === "textblock" ? [] : list ? [richContainer("listItem",[{type:"paragraph"}])] : [{type:"paragraph"}];
    return {block:richContainer(name,content,attrs),delta:(rule === "textblock" ? 0 : list ? 2 : 1)-tail.text.length};
  }
}
function richShortcuts(node,session,editable) {
  const active = session.plugins.filter(p=>p.options?.bindings || p.keys);
  if (!active.length && !session.suggestions) return;
  const normalize = name => name.toLowerCase().replace(/^arrow/,"").replace(/-/g,"+").split("+").sort().join("+");
  const commands = new Map();
  const captures = () => {
    commands.clear();
    const keys = [];
    if (session.suggestions) for (const [key,entry] of session.suggestions) {
      const enabled = entry.capture();
      if (!enabled) continue;
      for (const name of ["Escape",...enabled === 2 ? entry.options.captureKeys ?? [] : []]) {
        keys.push(name.replace(/^Arrow/,""));
        commands.set(normalize(name),()=>session.run(name === "Escape" ? exitSuggestion(key) : {type:"suggestionKey",key,value:name}));
      }
    }
    for (const p of active) {
      const bindings = p.options?.bindings;
      const names = bindings ? Object.keys(bindings) : p.capturing ? p.keys : [];
      for (const name of names) {
        const k = normalize(name);
        if (commands.has(k)) continue;
        keys.push(name.replace(/^Arrow/,"").replace(/-/g,"+"));
        commands.set(k,bindings ? () => editable() && session.run(bindings[name]) : () => p.handler(name));
      }
    }
    return keys;
  };
  bindProp(node,"captureKeys",captures);
  prop(node,"onKeyDown",e => {
    if (e.isComposing) return;
    const mods = e.modifiers, parts = [normalize(e.key)];
    if (mods.platform) parts.push("mod");
    if (mods.alt) parts.push("alt");
    if (mods.control) parts.push("ctrl");
    if (mods.shift) parts.push("shift");
    commands.get(parts.sort().join("+"))?.();
  });
}
