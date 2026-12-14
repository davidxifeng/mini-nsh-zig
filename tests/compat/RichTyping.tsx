import {mount,Text,View,signal} from "nsh";
import {createRichEditor,RichEditor,history,setTextSelection,insertText,setMark,undo,
  type RichNodeJSON,type RichEditorRef} from "nsh/base";

function check(ok:boolean,label:string) { if (!ok) throw Error(label); }
const text=(text:string):RichNodeJSON=>({type:"text",text});
const marked=[text("x"),{...text("AB"),marks:[{type:"bold"}]},text("y")];
const linked=[{...text("abc"),marks:[{type:"link",attrs:{href:"https://nsh.test"}}]},text("d")];
const editor=(content:RichNodeJSON[])=>createRichEditor({
  content:[{type:"paragraph",content}],plugins:[history({})]
});
function runs(e:ReturnType<typeof editor>) {
  return e.getJSON().content?.[0].content?.map(n=>n.text+(n.marks?.[0]?.type??"")).join("|");
}
function replace(content:RichNodeJSON[],a:number,b:number,expected:string) {
  const e=editor(content);
  e.run(setTextSelection(a,b));
  if (a===b && content===linked) check(e.isActive("link")===(a===2),"link boundary");
  check(e.run(insertText("X")) && runs(e)===expected && e.selection.head===Math.min(a,b)+1,expected);
  check(e.run(undo()) && e.selection.anchor===a && e.selection.head===b,"restore selection");
  e.dispose();
}
replace(marked,2,4,"x|Xbold|y");
replace(marked,4,2,"x|Xbold|y");
replace(marked,4,5,"x|ABbold|X");
replace(linked,1,1,"X|abclink|d");
replace(linked,2,2,"aXbclink|d");
replace(linked,4,4,"abclink|Xd");
replace(linked,1,3,"Xclink|d");
replace(linked,1,4,"Xd");
replace(linked,2,4,"alink|Xd");

// NSH transaction.rs stored_marks_apply_to_typed_text_and_clear_on_a_step.
const stored=editor([text("ab")]);
stored.run(setTextSelection(2));
stored.run(setMark("bold"));
stored.run(insertText("x"));
check(runs(stored)==="a|xbold|b" && stored.selection.head===3,"stored mark");
stored.dispose();

// An edit in the middle changes both document and native offsets of
// later paragraphs. Preview must leave them alone.
const blocks=createRichEditor({content:["ab","cd","ef"].map(s=>({type:"paragraph",content:[text(s)]})),
  plugins:[history({})]});
blocks.run(setTextSelection(6));
const old=blocks.getText();
check(blocks.can(insertText("😀")) && blocks.getText()===old && blocks.resolve(10).start===9,"preview offsets");
blocks.run(insertText("😀"));
check(blocks.getText()==="ab\nc😀d\nef" && blocks.resolve(12).start===11 &&
  blocks.textBetween(11,13)==="ef","shift right");
blocks.run(setTextSelection(5,9));
blocks.run(insertText("x"));
check(blocks.getText()==="ab\nx\nef" && blocks.resolve(9).start===8 &&
  blocks.textBetween(8,10)==="ef","shift left");
blocks.dispose();

const e=editor(marked), status=signal("Type");
let ref!:RichEditorRef;
function type() {
  ref.setSelection(2,4);
  ref.insertText("X");
  status.set("Read");
}
function read() {
  check(runs(e)==="x|Xbold|y" && e.selection.head===3,"typed range");
  status.set("typing passed");
}
mount(()=><View style={{flex:1}}>
  <View onPress={()=>status()==="Type" ? type() : read()}><Text>{status()}</Text></View>
  <RichEditor testID="doc" editor={e} ref={r=>ref=r} style={{height:90}}/>
</View>);
