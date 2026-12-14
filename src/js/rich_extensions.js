// Resolve extension definitions and optional plugins at session construction.
// No per-key extension traversal or rebuilding the extension graph on edits.
// Set up the throwing properties only when an app explicitly drops its
// handle. Live extension resolution and transaction dispatch stay direct.
const droppedHandles = new WeakSet();
function disposableHandle(type) {
  const proto = type.prototype;
  const release = proto.dispose;
  const error = () => { throw TypeError(type.name+" is disposed"); };
  const invalid = {get:error,set:error,configurable:true};
  const fields = Object.getOwnPropertyNames(proto).filter(k=>k !== "constructor" && k !== "dispose");
  function dispose() {
    if (!(this instanceof type)) throw TypeError("Invalid "+type.name+" receiver");
    if (droppedHandles.has(this)) return;
    release?.call(this);
    droppedHandles.add(this);
    for (const key of Object.keys(this)) Object.defineProperty(this,key,invalid);
    for (const key of fields) Object.defineProperty(this,key,invalid);
  }
  Object.defineProperty(proto,"dispose",{value:dispose});
  Object.defineProperty(proto,Symbol.dispose,{value:dispose});
}
// The session retains the installed definition, including captured signals
// and compiled schema rules. Disposing its JS handle must not unload it.
function retainDefinition(value) {
  if (droppedHandles.has(value)) throw TypeError(value.constructor.name+" is disposed");
  return Object.assign(Object.create(Object.getPrototypeOf(value)),value);
}

export class RichExtension {
  constructor(config,options) {
    Object.assign(this,config);
    this.priority ??= 100;
    this.options = {...config.addOptions?.(),...config.options,...options};
    this.type = this.node ? "node" : this.mark ? "mark" : (config.type ?? "extension");
  }
  extend(spec) { return new RichExtension({...this,...spec}); }
  configure(options) { return new RichExtension(this,options); }
}
export function defineExtension(spec) {
  if (!spec?.name) throw Error("Missing extension name");
  return new RichExtension(spec);
}
disposableHandle(RichExtension);
const richRegistry = new Map();
const richDefault = Symbol("default extension");
function richBuiltin(name,type="extension",options) {
  const ext = new RichExtension({name,type},options);
  richRegistry.set(name,ext);
  // The static API belongs to the class. Only the configured instances
  // are disposable. Unconfigured kit members share their definitions.
  return class extends RichExtension {
    static [richDefault] = ext;
    constructor() { throw TypeError("Illegal constructor"); }
    static configure(options) { return ext.configure(options); }
    static extend(spec) { return ext.extend(spec); }
  };
}
export function richExtension(name,options) {
  const ext = richRegistry.get(name);
  if (!ext) throw Error("Unknown extension "+name);
  return ext.configure(options);
}
export const StarterKit = richBuiltin("starterKit");
export const Document = richBuiltin("doc","node");
export const Paragraph = richBuiltin("paragraph","node");
export const Heading = richBuiltin("heading","node");
export const Blockquote = richBuiltin("blockquote","node");
export const BulletList = richBuiltin("bulletList","node");
export const OrderedList = richBuiltin("orderedList","node");
export const ListItem = richBuiltin("listItem","node");
export const TaskList = richBuiltin("taskList","node");
export const TaskItem = richBuiltin("taskItem","node");
export const CodeBlock = richBuiltin("codeBlock","node");
export const CodeBlockHighlight = richBuiltin("codeBlockHighlight","extension",{defaultLanguage:null});
export const HardBreak = richBuiltin("hardBreak","node");
export const HorizontalRule = richBuiltin("horizontalRule","node");
export const RichImage = richBuiltin("image","node");
export const Bold = richBuiltin("bold","mark");
export const Italic = richBuiltin("italic","mark");
export const Strike = richBuiltin("strike","mark");
export const Code = richBuiltin("code","mark");
export const Underline = richBuiltin("underline","mark");
export const RichLink = richBuiltin("link","mark");
export const Highlight = richBuiltin("highlight","mark");
export const Subscript = richBuiltin("subscript","mark");
export const Superscript = richBuiltin("superscript","mark");
export const RichTextStyle = richBuiltin("textStyle","mark");
export const TextAlign = richBuiltin("textAlign");
export const History = richBuiltin("history");
export const TrailingNode = richBuiltin("trailingNode");
export const Typography = richBuiltin("typography");
export const ListKeymap = richBuiltin("listKeymap");
export const TableKit = richBuiltin("tableKit");
richBuiltin("text","node");
const richStarterNames = [...richRegistry.keys()].filter(n=>n !== "tableKit" && n !== "starterKit");
export const Details = richBuiltin("details","node");
function richInstall(session,options) {
  if (options.extensions && options.schema) throw Error("Choose either a schema or extensions");
  session.plugins = [...(options.plugins ?? [])];
  const seen = new Set(), disabled = new Set();
  const installed = [];
  function add(e) {
    if (seen.has(e.name)) throw Error("Duplicate extension "+e.name);
    seen.add(e.name);
    installed.push(e);
    if (e.name === "starterKit") {
      for (const name of richStarterNames) {
        const opt = e.options?.[name];
        if (opt === false) disabled.add(name);
        else add(opt ? richExtension(name,opt) : richRegistry.get(name));
      }
    }
  }
  for (const ext of options.extensions ?? []) add(ext[richDefault] ?? retainDefinition(ext));
  for (const name of seen) disabled.delete(name);
  if (disabled.size) session.disabledTypes = disabled;
  session.extensions = installed.sort((a,b)=>b.priority-a.priority);
  for (const e of session.extensions) {
    const opts = e.options;
    if (e.name === "tableKit" && opts.table !== false) session.tableOptions = opts.table ?? {};
    if (e.name === "table") session.tableOptions = opts;
    if (e.name === "heading") session.levels = opts.levels;
    if (e.name === "history") session.plugins.push(history(opts));
    if (e.name === "link") session.plugins.push(link(opts));
    if (e.name === "typography") session.plugins.push(inputRules(typographyRules().filter(r=>opts[r.replacement] !== false)));
    if (e.addProseMirrorPlugins) session.plugins.push(...e.addProseMirrorPlugins(opts));
    if (e.addInputRules) session.plugins.push(inputRules(e.addInputRules(opts)));
    if (e.addKeyboardShortcuts) session.plugins.push(richKeymap(e.addKeyboardShortcuts(opts)));
    if (e.addCommands) session.custom = {...e.addCommands(opts),...session.custom};
  }
  session.plugins = session.plugins.map(retainDefinition);
  if (seen.has("starterKit")) {
    const bindings = starterKeymap().options.bindings;
    for (const [k,c] of Object.entries(bindings)) if (disabled.has(c.name)) delete bindings[k];
    session.plugins.push(richKeymap(bindings));
  }
  session.hasDetails = seen.has("details");
  session.inputRules = seen.has("starterKit") || options.extensions == null;
  session.trailing = seen.has("trailingNode") || session.plugins.some(p=>p.key === "starterKit");
}

export const suggestion = options => richPlugin("suggestion",options);
export const replaceSuggestion = (content,key) => ({type:"replaceSuggestion",content,key});
export const setSuggestionOpen = (open,key) => ({type:"suggestionOpen",open,key});
export const exitSuggestion = key => ({type:"dismiss",key});
function richSuggestionState(previous,opts,session) {
  const idle = {active:false,range:{from:0,to:0},keyCount:previous?.keyCount ?? 0,open:false};
  const {from:pos,empty} = session.selection;
  if (!empty) return idle;
  const row = richRow(session.index.rows,pos);
  if (!row || row.atom || pos <= row.from || pos > row.to) return idle;
  const text = row.text.slice(0,pos-row.from), token = opts.char ?? "@";
  const start = opts.allowToIncludeChar ? text.indexOf(token) : text.lastIndexOf(token);
  if (start < 0 || (start && (opts.startOfLine || !opts.anyPrefix &&
      !(opts.allowedPrefixes ?? [" "]).some(s=>s.includes(text[start-1]))))) return idle;
  const query = text.slice(start+token.length);
  if ((!opts.allowSpaces && /\s/.test(query)) || query.includes("\n")) return idle;
  const from = row.from+start;
  if (previous?.dismissed === from) return {...idle,dismissed:from};
  const same = previous?.active && previous.range.from === from;
  return {...idle,active:true,open:same && previous.query === query ? previous.open : true,
    decorationId:same ? previous.decorationId : "suggestion-"+session.revision+"-"+from,
    range:{from,to:pos},text:text.slice(start),query,lastKey:previous?.lastKey};
}
function richUpdateSuggestions(session,cmd) {
  for (const [key,entry] of session.suggestions) {
    const state = richSuggestionState(entry.state,entry.options,session);
    if (cmd?.key === key) {
      if (cmd.type === "dismiss") Object.assign(state,{active:false,open:false,dismissed:state.range.from,range:{from:0,to:0}});
      if (cmd.type === "suggestionOpen") state.open = !!cmd.open;
      if (cmd.type === "suggestionKey") { state.lastKey = cmd.value; ++state.keyCount; }
    }
    entry.state = state;
    entry.capture.set(state.active ? state.open ? 2 : 1 : 0);
  }
}
