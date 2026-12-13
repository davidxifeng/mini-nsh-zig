import { mount, Text } from "nsh";
import { TextView, type MarkdownExtension } from "nsh/base";

const ext:MarkdownExtension[]=[
  {name:"bad",pattern:"("},
  {name:"empty",pattern:"x*"},
  {name:"mention",pattern:"@(?<person>\\w+)"},
  {name:"later",pattern:"@."},
  {name:"topic",pattern:"#(\\w+)"},
  {name:"chart",language:"chart"}
];
const doc=TextView.parse("Hi @李 #zig @x! `@code` [@link](#top)\n\n~~~chart info here\n1 2 3\n~~~",{},ext);
const p=doc.blocks[0],code=doc.blocks[1];
if (p.type!=="paragraph" || code.type!=="custom" || code.name!=="chart" || code.text!=="1 2 3"
    || code.attributes?.meta!=="info here") throw Error(JSON.stringify(doc));
const hits=p.content.filter(n=>n.type==="custom").map(n=>n.name+":"+(n.attributes?.person??"-")+":"+n.attributes?.["1"]);
if (hits.join(" ")!=="mention:李:李 topic:-:zig mention:x:x" || TextView.plainText(doc)!=="Hi @李 #zig @x! @code @link\n\n1 2 3")
  throw Error(JSON.stringify(p));
const repeated=TextView.parse("xx @name ".repeat(500),{},ext).blocks[0];
if(repeated.type!=="paragraph" || repeated.content.filter(n=>n.type==="custom").length!==1000)
  throw Error("match count");
const containers=TextView.parse("before\n::::NOTE[Hi]{.a #anchor .b kind='tip one'}\n**ok**\n:::note\n~~~\n:::\n~~~\n:::\n::::\nafter",{},[{name:"aside",container:"note"}]);
const aside=containers.blocks[1];
if (containers.blocks.length!==3 || aside.type!=="custom" || aside.name!=="aside" || aside.attributes?.id!=="anchor"
    || aside.attributes?.class!=="a b" || aside.attributes?.label!=="Hi" || aside.attributes?.kind!=="tip one"
    || aside.children?.[0]?.type!=="paragraph" || aside.children[0].content[0].type!=="strong"
    || aside.children[1].type!=="custom" || aside.children[1].children?.[0]?.type!=="codeBlock"
    || aside.children[1].children[0].code!==":::") throw Error(JSON.stringify(containers));
const tags=[{name:"note",tag:"callout"},...ext];
const raw="<Callout kind='info &amp; tip'>\nHi <b>bold</b>\n</Callout>";
for (const view of [TextView.parse(raw,{},tags),TextView.parseHtml(raw,tags)]) {
  const el=view.blocks[0];
  if (el.type!=="custom" || el.name!=="note" || el.attributes?.kind!=="info & tip" ||
      el.text!=="Hi bold" || el.children?.[0].type!=="paragraph" || el.children[0].content[1]?.type!=="strong")
    throw Error(JSON.stringify(view));
}
const row=TextView.parse("Hi <callout>@李</callout>!",{},tags).blocks[0];
if(row.type!=="paragraph" || row.content[1].type!=="custom" || row.content[1].content?.[0]?.type!=="custom"
  || TextView.plainText(TextView.parse("<p>Raw</p>",{html:false}))!=="<p>Raw</p>"
  || TextView.plainText(TextView.parse("<US tech> up"))!=="<US tech> up") throw Error(JSON.stringify(row));
const flat=TextView.parse("[a**b**c](url) ![alt](x)",{links:false,images:false}).blocks[0];
if(flat.type!=="paragraph" || flat.content.length!==3 || flat.content[1].type!=="strong" ||
    flat.content[2].type!=="text" || flat.content[2].text!=="c alt") throw Error(JSON.stringify(flat));
mount(()=><Text>{hits.join(" ")}</Text>);
