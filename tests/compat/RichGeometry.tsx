import { Text, View, signal, mount } from "nsh";
import { createRichEditor, RichEditor } from "nsh/base";

const doc = createRichEditor({content:"A\nB"});
const state = signal("start");
const shown = signal(true);
function check() {
  const box = doc.pageNodeRect(0);
  if (!shown()) {
    if (!box && !doc.pageCoordsAtPos(1)) state.set("detached");
    return;
  }
  const target = doc.pageNodeRect(3);
  const caret = doc.pageCoordsAtPos(1);
  if (caret && doc.posAtPageCoords(caret) === 1 && box && target && target.y > box.y && box.width > 0) {
    doc.dragBlock(0,box);
    doc.dragTo({x:target.x,y:target.y+target.height-1});
    doc.endDrag();
    state.set("boxes passed");
  }
}
mount(() => <View style={{flex:1,padding:10}}>
  {shown() ? <RichEditor testID="doc" editor={doc}/> : null}
  <View testID="check" onPress={check}><Text>{state()}</Text></View>
  <View testID="remove" onPress={() => shown.set(false)}><Text>Remove</Text></View>
</View>);
