// Compile content expressions once per schema. Match one symbol per child,
// irrespective of the number of inline characters or the size of its subtree.
function richContent(specs) {
  const symbols = new Map(), groups = new Map(), rules = new Map();
  for (const [name,spec] of Object.entries(specs)) {
    const symbol = String.fromCharCode(0x100+symbols.size);
    symbols.set(name,symbol);
    for (const group of (spec.group ?? "").split(/\s+/)) {
      if (group) groups.set(group,(groups.get(group) ?? "")+symbol);
    }
  }
  for (const [name,spec] of Object.entries(specs)) {
    if (!spec.content) continue;
    const expr = spec.content.replace(/\s+|[a-zA-Z_]\w*|\{\s*\d+\s*(?:,\s*\d*\s*)?\}|./g,token => {
      if (symbols.has(token)) return symbols.get(token);
      if (groups.has(token)) return "["+groups.get(token)+"]";
      if (/^[+*?()|]$/.test(token) || token.startsWith("{") && token.endsWith("}") || !token.trim()) return token.replace(/\s/g,"");
      throw new Error("Unknown content term "+token);
    });
    rules.set(name,new RegExp("^(?:"+expr+")$"));
  }
  return (type,content) => {
    const rule = rules.get(type);
    return rule ? rule.test(content.map(c => symbols.get(c.type)).join("")) : !content.length;
  };
}
class RichFitError extends Error {}
export class RichSchema {
  constructor(spec) {
    this.topNode = spec.topNode ?? "doc";
    this.spec = spec;
    this.nodes = Object.keys(spec.nodes);
    this.marks = Object.keys(spec.marks ?? {});
    if (!this.nodes.includes(this.topNode) || !this.nodes.includes("text")) throw Error("Missing top or text node");
    this.fits = richContent(spec.nodes);
    this.atoms = new Map(Object.entries(spec.nodes).filter(([name,s]) =>
      !s.content && !["text","hardBreak","horizontalRule"].includes(name)));
  }
  check(doc) {
    if (doc.type !== this.topNode) throw Error("Expected "+this.topNode);
    return this.normalize(doc);
  }
  // A slice can leave its two boundary paths incomplete until the join.
  normalize(node,openStart=0,openEnd=0,retained,asMark=false) {
    const normalize = (n,start,end,mark=false) => {
      if (retained?.has(n) && !start && !end) return n;
      const specs = mark ? this.spec.marks : this.spec.nodes;
      if (!specs || !Object.hasOwn(specs,n.type)) throw Error("Unknown rich type "+n.type);
      const spec = specs[n.type], out = {type:n.type};
      if (spec.attrs) {
        out.attrs = {};
        for (const [key,attr] of Object.entries(spec.attrs)) {
          if (n.attrs && Object.hasOwn(n.attrs,key)) out.attrs[key] = n.attrs[key];
          else if (Object.hasOwn(attr,"default")) out.attrs[key] = attr.default;
          else throw Error("Missing attribute "+key+" for "+n.type);
        }
      }
      if (mark) return out;
      if (n.type === "text") {
        if (typeof n.text !== "string" || !n.text) throw Error("Expected nonempty text");
        out.text = n.text;
      }
      if ((start || end) && !spec.content) throw Error("Open slice ends at a leaf");
      const children = (n.content ?? []).map((c,i,a) =>
        normalize(c,i===0 && start ? start-1 : 0,i===a.length-1 && end ? end-1 : 0));
      if (!start && !end) this.checkContent(n.type,children);
      if (children.length) out.content = children;
      if (n.marks?.length) out.marks = n.marks.map(m => normalize(m,0,0,true));
      return out;
    };
    return normalize(node,openStart,openEnd,asMark);
  }
  checkContent(type,children) {
    if (!this.fits(type,children) || this.spec.nodes[type].marks === "" && children.some(c => c.marks?.length))
      throw new RichFitError("Invalid content for "+type);
  }
  parse(content,format) {
    if (format === "json" && typeof content === "string") content = JSON.parse(content);
    const doc = typeof content === "object" && content?.type === this.topNode ?
      content : richDocument(content,format,true,this.atoms);
    return this.check(doc);
  }
  parseMarkdown(text) { return this.parse(text,"markdown"); }
  serialize(doc,format="markdown") {
    const tree = this.check(doc);
    if (format === "json") return JSON.stringify(tree);
    if (format === "html") return richHTML(tree.content,this.atoms);
    if (format === "text") return richPlain(tree.content,this.atoms);
    if (format === "markdown") return richMarkdown(tree.content,this.atoms);
    throw Error("Unsupported rich format "+format);
  }
}
// Compile the view schema only for an explicit document replacement.
function richViewSchema(session) {
  if (session.schema) return session.schema;
  const base = defaultRichAttrs ??= starterSchema();
  if (!session.extensions.length) return base;
  if (session.viewSchema) return session.viewSchema;
  const nodes = {...base.spec.nodes}, marks = {...base.spec.marks};
  for (const name of session.disabledTypes ?? []) { delete nodes[name]; delete marks[name]; }
  for (const e of session.extensions) {
    if (e.node) nodes[e.name] = e.node;
    if (e.mark) marks[e.name] = e.mark;
  }
  if (session.hasDetails) Object.assign(nodes,{
    details:{group:"block",content:"detailsSummary detailsContent",attrs:{open:{default:true}}},
    detailsSummary:{content:"inline*"},detailsContent:{content:"block+"}
  });
  if (session.tableOptions) {
    const attrs = {rowspan:{default:1},colspan:{default:1},colwidth:{default:null}};
    const cell = {content:"block+",attrs};
    Object.assign(nodes,{table:{group:"block",content:"tableRow+"},
      tableRow:{content:"(tableCell|tableHeader)+"},tableCell:cell,tableHeader:cell});
  }
  return session.viewSchema = new RichSchema({nodes,marks});
}
export function defineSchema(spec) { return new RichSchema(spec); }
export function starterSchema() {
  const paragraph = {group:"block",content:"inline*",attrs:{textAlign:{default:null}}};
  const listItem = {content:"paragraph block*"};
  const attrs = props => Object.fromEntries(Object.entries(props).map(([k,v]) => [k,{default:v}]));
  return defineSchema({
    nodes:{
      doc:{content:"block+"},paragraph,text:{group:"inline",inline:true},
      heading:{...paragraph,attrs:attrs({level:1,textAlign:null})},
      blockquote:{group:"block",content:"block+"},
      bulletList:{group:"block",content:"listItem+"},
      orderedList:{group:"block",content:"listItem+",attrs:attrs({start:1})},listItem,
      taskList:{group:"block",content:"taskItem+"},taskItem:{...listItem,attrs:attrs({checked:false})},
      codeBlock:{group:"block",content:"text*",marks:"",attrs:attrs({language:null})},
      hardBreak:{group:"inline",inline:true},horizontalRule:{group:"block"},
      image:{group:"inline",inline:true,attrs:{src:{},...attrs({title:null,alt:null})}}
    },
    marks:{link:{inclusive:false,attrs:{href:{},title:{default:null}}},italic:{},bold:{},strike:{},underline:{},code:{excludes:"_"},
      highlight:{attrs:attrs({color:null})},subscript:{},superscript:{},textStyle:{attrs:attrs({color:null,fontSize:null,fontFamily:null})}}
  });
}

function richMarkdown(nodes,types) {
  const title = a => a.title ? ' "' + a.title.replace(/"/g,'\\"') + '"' : "";
  const inline = n => {
    const a = n.attrs ?? {};
    if (n.type === "hardBreak") return "  \n";
    if (n.type === "image") return "!["+(a.alt ?? "")+"]("+a.src+title(a)+")";
    if (n.type !== "text") return richAtomText(types,n);
    let s = n.marks?.some(m => m.type === "code") ? n.text : n.text.replace(/[\\*_\x60[\]]/g,"\\$&");
    for (const m of (n.marks ?? []).slice().reverse()) {
      const tag = {bold:"**",italic:"*",strike:"~~",code:"\x60"}[m.type];
      if (tag) s = tag+s+tag;
      if (m.type === "link") s = "["+s+"]("+m.attrs.href+title(m.attrs)+")";
    }
    return s;
  };
  const blocks = arr => arr.map(render).join("\n\n");
  const render = n => {
    const a = n.attrs ?? {}, c = n.content ?? [];
    switch (n.type) {
      case "paragraph": return c.map(inline).join("");
      case "heading": return "#".repeat(a.level ?? 1)+" "+c.map(inline).join("");
      case "codeBlock": return "\x60\x60\x60"+(a.language ?? "")+"\n"+c.map(t=>t.text).join("")+"\n\x60\x60\x60";
      case "horizontalRule": return "---";
      case "blockquote": return blocks(c).replace(/^/gm,"> ");
      case "bulletList": case "orderedList": case "taskList":
        return c.map((li,i) => {
          const prefix = n.type === "orderedList" ? ((a.start ?? 1)+i)+". " :
            n.type === "taskList" ? (li.attrs?.checked ? "- [x] " : "- [ ] ") : "- ";
          return prefix+blocks(li.content).replace(/\n/g,"\n"+" ".repeat(prefix.length));
        }).join("\n");
      case "table": {
        const lines = c.map(r => "| "+r.content.map(cell => blocks(cell.content).replace(/\|/g,"\\|")).join(" | ")+" |");
        if (c.length) lines.splice(1,0,"| "+"--- | ".repeat(c[0].content.length).trimEnd());
        return lines.join("\n");
      }
      default: return c.length ? blocks(c) : inline(n);
    }
  };
  return blocks(nodes);
}
