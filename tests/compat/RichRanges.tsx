import {mount,Text,View,signal} from "nsh";
import {createRichEditor,history,undo,redo,insertText,insertContent,command,setTextSelection,deleteRange,
  type RichNodeJSON,type RichTransactionJSON,RichEditor,type RichEditorRef} from "nsh/base";

const p=(text:string):RichNodeJSON=>({type:"paragraph",content:[{type:"text",text}]});
const quote=(...content:RichNodeJSON[]):RichNodeJSON=>({type:"blockquote",content});
const list=(...items:string[]):RichNodeJSON=>({type:"bulletList",
  content:items.map(s=>({type:"listItem",content:[p(s)]}))});
function shape(n:RichNodeJSON):string {
  return n.text ?? n.type+"("+(n.content??[]).map(shape).join(",")+")";
}
function check(ok:boolean,label:string) { if (!ok) throw Error(label); }
function edit(content:RichNodeJSON[]) {return createRichEditor({content,plugins:[history({})]});}
function range(doc:RichNodeJSON[],a:number,b:number,text:string,after:RichNodeJSON[],pos:number,blocks=false) {
  const e=edit(doc), old=shape(e.getJSON()), target=shape({type:"doc",content:after});
  e.run(setTextSelection(a,b));
  const tr:RichTransactionJSON[]=[];
  e.dispatchTransaction=t=>{tr.push(t);};
  const cmd=blocks ? insertContent(text) : insertText(text);
  check(e.can(cmd) && !tr.length && e.run(cmd) && shape(e.getJSON())===old,"preview");
  check(tr.length===1 && tr[0].steps.length===1,"one step");
  e.dispatchTransaction=null;
  e.applyTransaction(tr[0]);
  check(shape(e.getJSON())===target && e.selection.head===pos && e.selection.anchor===pos,"apply "+target+" "+shape(e.getJSON()));
  check(e.run(undo()) && shape(e.getJSON())===old && e.selection.anchor===a && e.selection.head===b,"undo range");
  check(e.run(redo()) && shape(e.getJSON())===target && e.selection.head===pos,"redo range");
  const other=edit(doc);
  other.run(setTextSelection(a,b));
  other.dispatch({...tr[0],id:undefined});
  check(shape(other.getJSON())===target && other.selection.head===pos,"replay "+target);
  e.dispose();other.dispose();
}
const fromQuote=[quote(p("abc")),p("def")], toQuote=[p("abc"),quote(p("def"))];
range(fromQuote,10,3,"Z",[quote(p("aZf"))],4);
range(toQuote,2,9,"Z",[p("aZf")],3);
range(fromQuote,3,10,"",[quote(p("af"))],3);
range(toQuote,1,7,"",[quote(p("def"))],2);
range([quote(p("abc")),quote(p("def"))],3,10,"Z",[quote(p("aZef"))],4);
range([p("abc"),quote(p("def"),p("xyz")),p("ghi")],2,9,"Z",[p("aZf"),quote(p("xyz")),p("ghi")],3);
range([list("abc","def","ghi")],4,12,"Z",[list("aZf","ghi")],5);
range([p("abc"),list("def","ghi")],2,10,"Z",[p("aZf"),list("ghi")],3);
range(fromQuote,2,10,"",[p("f")],1);
range(fromQuote,2,11,"",[{type:"paragraph"}],1);
range([quote(p("abc"),p("def"))],2,7,"",[quote(p("def"))],2);
range([list("abc","def")],3,13,"",[{type:"paragraph"}],1);
range([list("abc","def","ghi")],3,10,"",[list("def","ghi")],3);
range([p("abc"),quote(p("def"),p("xyz"))],1,12,"",[quote(p("xyz"))],2);
// Text commands keep literal UTF-16 units. A paste or insertContent fits
// paragraphs instead, with two positions between the resulting textblocks.
range([p("abc")],2,3,"x\ny",[p("ax\nyc")],5);
range([p("abc")],2,3,"a\r\nb",[p("aa\r\nbc")],6);
range(fromQuote,10,3,"x\ny",[quote(p("ax\nyf"))],6);
range(toQuote,2,9,"x\ny",[p("ax\nyf")],5);
range([list("abc","def","ghi")],4,12,"x\ny",[list("ax\nyf","ghi")],7);
range(fromQuote,3,10,"x\ny",[quote(p("ax"),p("yf"))],7,true);
range(toQuote,2,9,"x\ny",[p("ax"),p("yf")],6,true);
range([quote(p("abc")),quote(p("def"))],3,10,"x\ny",[quote(p("ax"),p("yef"))],7,true);
range([p("abc"),list("def","ghi")],2,10,"x\ny",[p("ax"),p("yf"),list("ghi")],6,true);
range([p("abc")],2,3,"x\n\nz",[p("ax"),{type:"paragraph"},p("zc")],8,true);
const multi=edit(fromQuote);
multi.run(setTextSelection(3,10));
check(multi.pasteText("x\ny") && shape(multi.doc)==="doc(blockquote(paragraph(ax),paragraph(yf)))" &&
  multi.selection.head===7 && multi.run(undo()) && shape(multi.doc)===shape({type:"doc",content:fromQuote}),"paste");
const split=edit([p("abc")]);
split.run(setTextSelection(2,3));
check(split.run(command("splitBlock")) && shape(split.doc)==="doc(paragraph(a),paragraph(c))" &&
  split.selection.head===4,"split");
const del=edit(fromQuote);
check(del.run(deleteRange({from:3,to:10})) && del.getText()==="af" && del.selection.head===2,"delete command");
del.dispose();

const live=edit(fromQuote),status=signal("Replace");
let ref!:RichEditorRef;
function press() {
  if (status()==="Replace") {
    ref.setSelection(3,10);
    ref.insertText("😀");
    status.set("Inspect");
  } else {
    check(live.getText()==="a😀f" && live.selection.head===5 && live.undoDepth===1,"typed cross-block");
    status.set("ranges passed");
  }
}
mount(()=><View style={{flex:1}}>
  <View onPress={press}><Text>{status()}</Text></View>
  <RichEditor editor={live} testID="doc" style={{height:100}} ref={r=>ref=r}/>
</View>);
