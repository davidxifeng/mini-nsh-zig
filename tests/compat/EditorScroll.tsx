import { View, Text, signal, mount } from "nsh";
import { Editor, type EditorRef } from "nsh/base";

const text = Array.from({length:20},(_,i) => "row"+i).join("\n");
const beyond = signal<number|boolean|undefined>(undefined);
const margin = signal<number|null>(null);
const metrics = signal(""), result = signal("");
let code!: EditorRef, grow!: EditorRef;
const pos = (line:number) => ({line,column:0});
mount(() => <View>
  <Editor ref={r => code=r} testID="code" style={{width:220,height:100}} softWrap
    defaultValue={text} lineHeight={20} scrollBeyondLastLine={beyond()} cursorSurroundingLines={margin()}
    onScroll={e => metrics.set("scroll "+e.offset.y+"/"+e.contentSize.height)}/>
  <Editor ref={r => grow=r} testID="grow" style={{width:220}} minRows={1} maxRows={3}
    lineHeight={20} defaultValue={text} scrollBeyondLastLine={9}/>
  <Text>{metrics()}</Text>
  <Text>{result()}</Text>
  <View testID="inspect" onPress={async () => {
    const range = await code.visibleRange();
    const offset = await code.scrollOffset(), auto = await grow.scrollOffset();
    result.set([offset.x,offset.y,range.start.line,range.end.line,range.end.column,auto.y].join("/"));
  }}/>
  <View testID="bottom" onPress={() => {
    code.setScrollOffset({x:300,y:1e7});
    grow.setScrollOffset({x:0,y:1e7});
  }}/>
  <View testID="tail" onPress={() => {
    code.setValue("a\nb\nc\nd\ne\nf\ng\n");
    code.foldRange({startLine:3,endLine:7});
    beyond.set(8);
  }}/>
  <View testID="custom" onPress={() => beyond.set(2)}/>
  <View testID="none" onPress={() => beyond.set(false)}/>
  <View testID="screen" onPress={() => beyond.set(true)}/>
  <View testID="far" onPress={() => margin.set(12)}/>
  <View testID="edge" onPress={() => margin.set(0)}/>
  <View testID="reverse" onPress={() => code.setSelections([{anchor:pos(18),head:pos(2)}])}/>
  <View testID="down" onPress={() => code.scrollToLine(10)}/>
  <View testID="last" onPress={() => code.goToLine(19)}/>
  <View testID="center" onPress={() => code.revealPosition(pos(8),true)}/>
  <View testID="partial" onPress={() => code.setScrollOffset({x:0,y:15})}/>
  <View testID="fold" onPress={() => code.foldRange({startLine:1,endLine:5})}/>
</View>);
