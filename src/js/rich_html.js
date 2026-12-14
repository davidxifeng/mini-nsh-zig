// Schema-directed HTML interchange for rich documents. Parse data only:
// no DOM, script execution, image loads or access to the system clipboard.
const richTags = {
  paragraph:"p",blockquote:"blockquote",codeBlock:"pre",horizontalRule:"hr",
  orderedList:"ol",bulletList:"ul",listItem:"li",table:"table",tableRow:"tr",tableHeader:"th",tableCell:"td",
  image:"img",hardBreak:"br",
};
const richMarkTags = {bold:"strong",italic:"em",strike:"s",underline:"u",code:"code",link:"a"};
const richBlockNames = Object.fromEntries(Object.entries(richTags).map(([name,tag]) => [tag,name]));
const richMarkNames = {...Object.fromEntries(Object.entries(richMarkTags).map(([name,tag]) => [tag,name])),
  b:"bold",i:"italic",del:"strike",strike:"strike"};
function richEscape(s) {
  return String(s).replaceAll("&","&amp;").replaceAll("<","&lt;").replaceAll(">","&gt;").replaceAll('"',"&quot;");
}
function richDecode(s) {
  const named = {amp:"&",lt:"<",gt:">",quot:'"',apos:"'",nbsp:"\u00a0"};
  return s.replace(/&(#x[\da-f]+|#\d+|amp|lt|gt|quot|apos|nbsp);/gi,(match,key) => {
    if (key[0] !== "#") return named[key.toLowerCase()];
    const n = key[1].toLowerCase() === "x" ? parseInt(key.slice(2),16) : parseInt(key.slice(1),10);
    return n && n <= 0x10ffff && !(n >= 0xd800 && n <= 0xdfff) ? String.fromCodePoint(n) : "\ufffd";
  });
}
function richURL(value) {
  if (value == null) return null;
  const compact = String(value).replace(/[\x00-\x20]/g,"");
  return /^(?:javascript|vbscript|data):/i.test(compact) && !/^data:image\/(?:png|gif|jpeg|webp);base64,/i.test(compact) ? null : value;
}
function richAtomText(types,node) {
  const template = types.get(node.type)?.renderText;
  return template?.replace(/\{([^{}]+)\}/g,(_,key) => node.attrs?.[key] ?? "") ?? "\ufffc";
}
function richPlain(nodes,types,separator="\n") {
  return nodes.map(node => {
    if (node.type === "text") return node.text;
    if (node.type === "hardBreak") return "\n";
    if (types.has(node.type)) return richAtomText(types,node);
    if (node.type === "tableRow") return richPlain(node.content ?? [],types,"\t");
    if (richTextBlock(node)) return richPlain(node.content ?? [],types,"");
    return richPlain(node.content ?? [],types);
  }).join(separator);
}
function richHTML(nodes,types) {
  function element(tag,attrs,content) {
    if (!/^[a-z][\w-]*$/i.test(tag) || /^(script|iframe|style|object|embed|base|link|meta)$/i.test(tag)) return content;
    let start = "<"+tag;
    for (let [name,value] of Object.entries(attrs)) {
      if (!/^[\w:-]+$/.test(name) || /^on/i.test(name)) continue;
      if (/^(href|src)$/i.test(name)) value = richURL(value);
      if (value != null) start += " "+name+'="'+richEscape(value)+'"';
    }
    return start+">"+(["br","img","hr"].includes(tag) ? "" : content+"</"+tag+">");
  }
  function render(node) {
    const {type,attrs={}} = node;
    let body = type === "text" ? richEscape(node.text) : (node.content ?? []).map(render).join("");
    const spec = types.get(type)?.toDOM;
    if (spec) {
      const [tag,props={},...children] = spec;
      const read = v => v && typeof v === "object" ? attrs[v.attr] : v;
      const values = Object.fromEntries(Object.entries(props).map(([k,v]) => [k,read(v)]));
      body = element(tag,values,children.map(v => richEscape(read(v) ?? "")).join(""));
    } else if (type === "details") body = element("details",attrs.open === false ? {} : {open:""},body);
    else if (type === "detailsSummary") body = element("summary",{},body);
    else if (type === "detailsContent") body = element("div",{},body);
    else if (type === "heading") body = element("h"+(attrs.level ?? 1),{},body);
    else if (type === "image") body = element("img",{src:attrs.src,alt:attrs.alt,title:attrs.title},"");
    else if (type === "codeBlock") body = element("pre",{},element("code",{},body));
    else if (Object.hasOwn(richTags,type))
      body = element(richTags[type],type === "orderedList" && attrs.start > 1 ? {start:attrs.start} : {},body);
    for (let i=(node.marks?.length ?? 0)-1; i>=0; --i) {
      const mark = node.marks[i], a = mark.attrs ?? {};
      if (Object.hasOwn(richMarkTags,mark.type))
        body = element(richMarkTags[mark.type],mark.type === "link" ? {href:a.href,title:a.title} : {},body);
    }
    return body;
  }
  return nodes.map(render).join("");
}
function richFromHTML(html,types) {
  const rules = [];
  for (const [type,schema] of types) for (const rule of schema.parseDOM ?? []) {
    const match = /^([\w-]+)((?:\[[\w-]+\])*)$/.exec(rule.tag);
    if (match) rules.push({type,tag:match[1].toLowerCase(),required:match[2].match(/[\w-]+/g) ?? [],attrs:rule.getAttrs});
  }
  const root = {content:[],marks:[]}, stack = [root];
  const token = /<!--[\s\S]*?-->|<\/?([a-z][\w:-]*)((?:[^>"']|"[^"]*"|'[^']*')*)>|<![^>]*>|[^<]+|</giy;
  const attribute = /([^\s"'=<>/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>]+)))?/g;
  const voids = new Set(["br","hr","img","input","meta","link","source","wbr","area","base","embed","param","col"]);
  const ignored = new Set(["script","style","head","iframe","object","svg","template","noscript"]);
  let match;
  while ((match=token.exec(html))) {
    const [raw,name,tail] = match, parent = stack.at(-1);
    if (raw.startsWith("<!")) continue;
    if (!name) {
      if (!parent.skip) {
        const text = richDecode(raw);
        if (parent.inline || text.trim() || parent.content.at(-1)?.type === "text")
          richAppend(parent.content,richTextNode(text,parent.marks));
      }
      continue;
    }
    const tag = name.toLowerCase();
    if (raw[1] === "/") {
      for (let j=stack.length-1;j>0;--j) if (stack[j].tag === tag) { stack.length=j; break; }
      continue;
    }
    const frame = {...parent,tag,skip:parent.skip || ignored.has(tag)};
    if (!frame.skip) {
      const attrs = Object.create(null);
      for (const [,k,dq,sq,bare] of tail.matchAll(attribute)) attrs[k.toLowerCase()] = richDecode(dq ?? sq ?? bare ?? "");
      const custom = rules.find(r => r.tag === tag && r.required.every(key => key in attrs));
      if (custom) {
        const values = {};
        for (const [key,source] of Object.entries(custom.attrs ?? {}))
          if (source in attrs) values[key] = attrs[source];
        richAppend(parent.content,{type:custom.type,attrs:values,...(parent.marks.length ? {marks:parent.marks} : {})});
        frame.skip = true;
      } else if (Object.hasOwn(richMarkNames,tag) && !parent.pre) {
        const type = richMarkNames[tag];
        const href = richURL(attrs.href);
        if (type !== "link" || href) frame.marks = [...parent.marks,
          type === "link" ? {type,attrs:{href,title:attrs.title ?? null}} : {type}];
      } else if (tag === "br" || tag === "hr") {
        parent.content.push({type:tag === "br" ? "hardBreak" : "horizontalRule"});
      } else if (tag === "img") {
        const src = richURL(attrs.src);
        if (src) parent.content.push({type:"image",attrs:{src,alt:attrs.alt,title:attrs.title}});
      } else if (tag === "details" || parent.tag === "details" && (tag === "summary" || tag === "div")) {
        const type = tag === "details" ? tag : tag === "summary" ? "detailsSummary" : "detailsContent";
        const node = {type,content:[]};
        if (type === "details") node.attrs = {open:"open" in attrs};
        parent.content.push(node);
        frame.content = node.content;
        frame.inline = type === "detailsSummary";
      } else if (/^h[1-6]$/.test(tag) || Object.hasOwn(richBlockNames,tag)) {
        const type = richBlockNames[tag] ?? "heading";
        const node = {type,content:[]};
        if (type === "heading") node.attrs = {level:Number(tag[1])};
        if (type === "orderedList") node.attrs = {start:Number(attrs.start) || 1};
        parent.content.push(node);
        frame.content = node.content;
        frame.inline = richTextBlock(node);
        frame.pre = tag === "pre";
      }
    }
    if (!voids.has(tag) && !tail.endsWith("/")) {
      if (stack.length >= 128) throw RangeError("Rich HTML nesting limit");
      stack.push(frame);
    }
  }
  function blocks(content) {
    const out = [];
    let para;
    for (const child of content) {
      if (child.type === "text" || child.type === "hardBreak" || child.type === "image" || types.get(child.type)?.inline) {
        if (!para) out.push(para = {type:"paragraph",content:[]});
        richAppend(para.content,child);
      } else {
        para = null;
        if (child.content && !richTextBlock(child)) child.content = blocks(child.content);
        if (!child.content?.length) delete child.content;
        out.push(child);
      }
    }
    return out;
  }
  return blocks(root.content);
}
