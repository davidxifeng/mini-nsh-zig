import { View, Text, signal, mount } from "nsh";
import { Editor, type EditorFoldRange, type EditorRef } from "nsh/base";
const folded = signal("-"), read = signal(""), enabled = signal(true);
let ref!: EditorRef;
const show = (ranges: EditorFoldRange[]) => ranges.map(r => r.startLine+"-"+r.endLine).join(" ") || "-";
const pos = (line:number,column=0) => ({line,column});
mount(() => <View style={{backgroundColor:"#ffffff"}}>
  <Editor testID="code" ref={r => ref=r} lineHeight={20} style={{height:180,width:320}} language="ts"
    defaultValue={"🍎\nfn {\n  if {\n    x\n\n    y\n  }\n}\n"} folding={enabled()}
    onFoldChange={e => folded.set(show(e.folds))}/>
  <Text>{"folds "+folded()}</Text>
  <Text>{read()}</Text>
  <View testID="fold" onPress={() => ref.foldRecursive(1)}/>
  <View testID="measure" onPress={async () => {
    const hidden = await ref.rangeBounds({start:pos(3),end:pos(3,3)});
    const last = await ref.rangeBounds({start:pos(7),end:pos(7,1)});
    read.set([hidden.length,last[0]?.bounds.origin.y,show(await ref.folds())].join("/"));
  }}/>
  <View testID="reveal" onPress={() => ref.revealPosition(pos(5),false)}/>
  <View testID="level" onPress={() => ref.foldLevel(2)}/>
  <View testID="clear" onPress={() => ref.run("unfoldAll")}/>
  <View testID="all" onPress={() => ref.run("foldAll")}/>
  <View testID="selection" onPress={() => ref.run("foldSelection")}/>
  <View testID="normalize" onPress={() => ref.setFolds([
    {startLine:3,endLine:99},{startLine:2,endLine:5},{startLine:1,endLine:3},{startLine:1,endLine:5}
  ])}/>
  <View testID="disable" onPress={() => enabled.set(false)}/>
</View>);
