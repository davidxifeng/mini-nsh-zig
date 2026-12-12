import { View, Text, signal, mount } from "nsh";
import { Editor, type EditorRef } from "nsh/base";

const lines = Array.from({length:30}, () => "a").join("\n");
const result = signal(""), metrics = signal("");
let code!: EditorRef, hidden!: EditorRef, wrapped!: EditorRef;
mount(() => <View>
  <Editor testID="code" ref={r => {if (r) code = r;}} style={{width:200,height:60}}
    defaultValue={lines} lineHeight={20} softWrap scrollBeyondLastLine={false}
    onScroll={e => metrics.set([e.offset.y,e.size.height,e.contentSize.height].join("/"))}/>
  <Editor ref={r => {if (r) hidden = r;}} style={{width:200,height:1,opacity:0}}
    readOnly value={lines} lineHeight={20} softWrap/>
  <Editor ref={r => {if (r) wrapped = r;}} style={{width:100,height:60}}
    value={"W".repeat(50)} lineHeight={20} softWrap/>
  <Editor testID="grow" minRows={1} maxRows={3} lineHeight={20} style={{width:200}}/>
  <Text>{metrics()}</Text>
  <Text>{result()}</Text>
  <View testID="end" onPress={async () => {
    code.setScrollOffset({x:100,y:1e7});
    hidden.setScrollOffset({x:0,y:1e7});
    const pos = await code.scrollOffset(), max = await hidden.scrollOffset();
    const range = await code.visibleRange();
    result.set([pos.x,pos.y,max.y,range.start.line,range.end.line].join("/"));
  }}/>
  <View testID="jump" onPress={async () => {
    code.goToLine(10);
    const box = await code.caretBounds();
    const rows = await wrapped.rangeBounds({start:{line:0,column:0},end:{line:0,column:50}});
    result.set([box?.bounds.origin.y,box?.bounds.size.height,rows.length > 1,rows[1]?.bounds.origin.y].join("/"));
  }}/>
</View>);
