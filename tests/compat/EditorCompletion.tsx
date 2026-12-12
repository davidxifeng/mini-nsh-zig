import { View, Text, signal, mount } from "nsh";
import { Editor, type EditorRef, type EditorCompletionItem } from "nsh/base";
let editor!: EditorRef;
const request = signal(""), accepted = signal(""), value = signal("🍎\n");
const items: EditorCompletionItem[] = [
  {label:"other",filterText:"private",sortText:"aaa"},
  {label:"print",kind:"function",detail:"(value)", documentation:"Write a value"},
  {label:"println"},
];
mount(() => <View>
  <Editor testID="code" ref={r => { if (r) editor = r; }} style={{width:300,height:120}}
    value={value()} onChange={e => value.set(e.value)} completion completionTriggerCharacters={["::","/"]}
    onCompletionRequest={e => {
      request.set([e.id,e.offset,e.position.line,e.queryStart,e.query,e.trigger,e.character ?? "-"].join("|"));
      if (e.trigger === "character") {
        editor.presentCompletions(e.id,[{label:"breath",insertText:"[breath]",
          range:{start:{line:1,column:0},end:e.position}}],true);
      } else editor.presentCompletions(e.id,items);
    }}
    onCompletionAccept={e => accepted.set(e.item.label)}
    inlineCompletionDelay={50} onInlineCompletionRequest={e => editor.presentInlineCompletion(e.id,"value")}/>
  <Text>{request()}</Text>
  <Text>accepted {accepted()}</Text>
  <View testID="stale" onPress={() => editor.presentCompletions(1,[{label:"BAD"}])}/>
  <View testID="invoke" onPress={() => editor.run("showCompletions")}/>
  <View testID="undo" onPress={() => editor.run("undo")}/>
</View>);
