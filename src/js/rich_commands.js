export const first = commands => ({type:"first",commands});
export const selectAll = () => ({type:"selectAll"});
export const wrapIn = (name,attrs) => ({type:"wrapIn",name,attrs});
export const wrapInList = (name,attrs) => ({type:"wrapInList",name,attrs});
export const lift = () => ({type:"lift"});
export const liftListItem = name => ({type:"liftListItem",name});
export const splitListItem = name => ({type:"splitListItem",name});
export const sinkListItem = name => ({type:"sinkListItem",name});

function richStructural(session,{type,name,attrs}) {
  const {rows,containers} = session.index;
  const {from,to,anchor,head} = session.selection;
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
function richShortcuts(node,session) {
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
        commands.set(k,bindings ? () => session.isEditable && session.run(bindings[name]) : () => p.handler(name));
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
