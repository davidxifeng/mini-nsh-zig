import { View, Text, signal, mount } from "nsh";
import { Editor, type EditorDiagnostic } from "nsh/base";

const state = signal(""), count = signal(0);
const pos = (column:number) => ({line:0,column});
const diagnostics: EditorDiagnostic[] = [
  {range:{start:pos(0),end:pos(5)},message:"first"},
  {range:{start:pos(0),end:pos(2)},message:"second"},
  {range:{start:pos(9),end:pos(9)},message:"end"}
];
mount(() => <View style={{padding:10}}>
  <Editor testID="code" style={{height:86,width:280}} defaultValue="alpha 🍎!" diagnostics={diagnostics}
    onHover={e => {
      count.set(count()+1);
      const box = e.pageBounds;
      const anchored = box.origin.x <= e.pagePosition.x && box.origin.x+box.size.width >= e.pagePosition.x &&
        box.origin.y <= e.pagePosition.y && box.origin.y+box.size.height >= e.pagePosition.y;
      state.set([e.offset,e.range.start.column,e.range.end.column,anchored,e.modifiers.platform,
        ...e.diagnostics.map(d => d.message+d.range.start.column)].join("/"));
    }}
    onContextMenu={({position,x,y,selection}) =>
      state.set(["menu",position.line,position.column,x>10,y>=10,!!selection].join("/"))}
    onHoverEnd={() => state.set("ended")}
    onTextPress={e => state.set(["press",e.offset,e.clicks,e.modifiers.platform].join("/"))}/>
  <Text>{count()+":"+state()}</Text>
</View>);
