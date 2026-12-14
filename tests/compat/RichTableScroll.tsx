import {mount, View, Text, signal} from "nsh";
import {RichEditor, StarterKit, TableKit, createRichEditor, type RichEditorTableMenu} from "nsh/base";
const paragraph=(text:string)=>({type:"paragraph",content:[{type:"text",text}]});
const row = (a:string,b:string) => ({type:"tableRow", content:[a,b].map(text=>({
  type:"tableCell",attrs:{colwidth:[110]},content:[paragraph(text)]
}))});
const editor=createRichEditor({extensions:[StarterKit,TableKit],content:{type:"doc",
  content:[paragraph("Title"),{type:"table",content:[row("a1","b1"),row("a2","b2"),row("a3","b3")]},paragraph("three"),paragraph("four"),paragraph("five"),paragraph("six")]}});
const log = signal("none"), state = signal("");
let count=0;
function menu(e:RichEditorTableMenu) {
  const {origin:p,size:s}=e.bounds;
  if (!Number.isFinite(p.x+p.y) || editor.selection.type !== "cell") throw Error("menu before selection");
  log.set([++count,e.table,e.row ?? "-",e.column ?? "-",Math.round(p.x),Math.round(p.y),s.width,s.height].join("/"));
}
function read() {
  const rows = editor.doc.content![1].content!;
  state.set(count+" "+rows.map(r=>r.content![0].content![0].content![0].text).join(",")+" "+editor.selection.type);
}
mount(()=><View style={{padding:16}}>
  <RichEditor testID="doc" editor={editor} style={{height:100,width:160}} styles={{tableDropIndicator:{backgroundColor:"#527aff"}}} onTableMenu={menu}/>
  <Text>{log()}</Text><Text>{state()}</Text>
  <Text testID="read" onPress={read}>Read</Text>
</View>);
