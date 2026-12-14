import {mount, View, Text, signal} from "nsh";
import {RichEditor, StarterKit, TableKit, createRichEditor, type RichEditorTableMenu} from "nsh/base";
const paragraph=(text:string)=>({type:"paragraph",content:[{type:"text",text}]});
const row = (a:string,b:string) => ({type:"tableRow", content:[a,b].map(text=>({
  type:"tableCell",attrs:{colwidth:[90]},content:[paragraph(text)]
}))});
const editor=createRichEditor({extensions:[StarterKit,TableKit],content:{type:"doc",
  content:[paragraph("Title"),{type:"table",content:[row("a1","b1"),row("a2","b2")]}]}});
const log = signal("none"), locked = signal(false), state = signal("");
let count=0;
function menu(e:RichEditorTableMenu) {
  const {origin:p,size:s}=e.bounds;
  if (!Number.isFinite(p.x+p.y) || editor.selection.type !== "cell") throw Error("menu before selection");
  log.set([++count,e.table,e.row ?? "-",e.column ?? "-",Math.round(p.x),Math.round(p.y),s.width,s.height].join("/"));
}
function read() {
  const cell = editor.doc.content![1].content![0].content![0];
  state.set(count+" "+cell.content![0].content![0].text+" "+editor.selection.type);
}
mount(()=><View style={{padding:16}}>
  <RichEditor testID="doc" editor={editor} style={{height:210}} editable={!locked()} onTableMenu={menu}/>
  <Text>{log()}</Text><Text>{state()}</Text>
  <Text testID="read" onPress={read}>Read</Text>
  <Text testID="lock" onPress={()=>locked.set(!locked())}>Lock</Text>
</View>);
