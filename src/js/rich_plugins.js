import { editorWords } from "nsh:rt";
export const characterCount = options => richPlugin("characterCount",options);
export const setCharacterLimit = limit => ({type:"limit",limit});
export const setLink = attrs => setMark("link",attrs);
export const toggleLink = attrs => toggleMark("link",attrs);
export const unsetLink = () => unsetMark("link");
export function withMention(schema,options={}) {
  const name = options.name ?? "mention";
  const mention = {inline:true,atom:true,group:"inline",
    attrs:{id:{default:null},label:{default:null}},renderText:(options.char ?? "@")+"{label}",
    toDOM:["span",{"data-type":name,"data-id":{attr:"id"}},{attr:"label"}]};
  return defineSchema({...schema.spec,nodes:{...schema.spec.nodes,[name]:mention}});
}
export function insertMention(range,id,label,name="mention") {
  return {type:"replace",range,content:[{type:name,attrs:{id,label:label ?? id}},richTextNode(" ")]};
}

const richSchemes = new Set(["http","https","ftp","ftps","mailto","tel","callto","sms","cid","xmpp"]);
function richAllowed(href,opts) {
  if (!href || typeof href !== "string" || richURL(href) == null) return false;
  const m = /^([a-z][a-z\d+.-]*):/i.exec(href.replace(/[\s\x00-\x20]/g,""));
  return !m || richSchemes.has(m[1].toLowerCase()) ||
    !!opts.protocols?.some(s=>s.toLowerCase() === m[1].toLowerCase());
}
function richAutoLink(block,opts) {
  const n = block.content.at(-1);
  if (n?.type !== "text" || n.marks?.some(m=>m.type === "code" || m.type === "link")) return;
  const m = /(?:^|\s)(\S+?)([.,!?;:]?\s+)$/.exec(n.text);
  if (!m) return;
  const text = m[1];
  let href = text;
  if (!/^[a-z][\w+.-]*:/i.test(text)) {
    if (/^[^@]+@[\w.-]+\.[a-z]{2,}$/i.test(text)) href = "mailto:"+text;
    else if (/^(?:[\w-]+\.)+[a-z]{2,}(?::\d+)?(?:[/?#].*)?$/i.test(text))
      href = (opts.defaultProtocol ?? "http")+"://"+text;
    else return;
  }
  if (!richAllowed(href,opts)) return;
  block.content.pop();
  richAppend(block.content,richTextNode(n.text.slice(0,-text.length-m[2].length),n.marks));
  richAppend(block.content,richTextNode(text,[...n.marks ?? [],{type:"link",attrs:{href}}]));
  richAppend(block.content,richTextNode(m[2],n.marks));
}

function richCount(index,mode) {
  if (mode === "nodeSize") return index.size+2;
  if (mode !== "textSize") throw TypeError("Unknown character count mode "+mode);
  return index.text.length-Math.max(0,index.rows.length-1);
}
function richCut(text,n) {
  if (n > 0 && n < text.length && /[\ud800-\udbff]/.test(text[n-1])) --n;
  return text.slice(0,Math.max(0,n));
}
