import { mount, signal, Text, View } from "nsh";
import {
  RichEditor, chain, createRichEditor, history, defineExtension, insertText, redo,
  setNodeAttribute, setTextSelection, undo, type RichNodeViewProps,
} from "nsh/base";

let calls = 0;
let shown: RichNodeViewProps;
const info = signal("");
const card = defineExtension({
  name:"card",
  node:{group:"block",atom:true,attrs:{raw:{},count:{default:0}}},
  addNodeView:() => props => {
    shown = props;
    const mount = ++calls;
    return <View testID="card" onPress={() => props.updateAttributes({raw:"B",count:2})}>
      <Text>{mount + "/" + props.node.attrs.raw + "/" + props.node.attrs.count}</Text>
    </View>;
  },
});
const session = createRichEditor({extensions:[card],plugins:[history({})],doc:{type:"doc",content:[
  {type:"paragraph",content:[{type:"text",text:"😀"}]},
  {type:"card",attrs:{raw:"A"}},{type:"paragraph"},
]}});
const snapshot = session.doc;
snapshot.content![1].attrs!.raw = "draft";
if (session.doc.content![1].attrs!.raw !== "A") throw Error("draft leaked");
if (session.run(chain([setTextSelection(2),insertText("bad"),setTextSelection(-1)])) ||
    session.undoDepth || session.revision || session.selection.head !== 1) throw Error("partial commit");
mount(() => <View style={{flex:1}}>
  <RichEditor editor={session} testID="rich"/>
  <View testID="edit" onPress={() => session.run(chain([setTextSelection(1),insertText("先")]))}><Text>Edit</Text></View>
  <View testID="read" onPress={() => info.set(String(shown.getPos()) + "/" + session.undoDepth)}><Text>{info()}</Text></View>
  <View testID="direct" onPress={() => session.run(setNodeAttribute(shown.getPos()!, "raw", "C"))}><Text>Direct</Text></View>
  <View testID="delete" onPress={() => shown.deleteNode()}><Text>Delete</Text></View>
  <View testID="undo" onPress={() => session.run(undo())}><Text>Undo</Text></View>
  <View testID="redo" onPress={() => session.run(redo())}><Text>Redo</Text></View>
</View>);
