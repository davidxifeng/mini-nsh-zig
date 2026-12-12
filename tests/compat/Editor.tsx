import { If, View, Text, signal, mount } from "nsh";
import { Editor, type EditorRef } from "nsh/base";
const value = signal("A🍎\n行");
const changes = signal(0), selected = signal(""), read = signal("");
const readonly = signal(false), shown = signal(true);
let ref: EditorRef | null = null;
mount(() => <View>
  <If when={shown()}>
    <Editor value={value()} softWrap readOnly={readonly()} autoFocus
      ref={r => {ref = r;}} testID="ed" accessibilityLabel="Body"
      style={{width:300,height:120}} fontSize={16} lineHeight={24}
      onChange={e => {changes.set(changes()+1); value.set(e.value);}}
      onSelectionChange={({selections}) => {
        const p = selections[selections.length-1].head;
        selected.set(p.line + ":" + p.column);
      }}/>
  </If>
  <Text>edits {changes()}</Text>
  <Text>pos {selected()}</Text>
  <Text>{read()}</Text>
  <View testID="insert" onPress={() => ref?.insert("Z")} />
  <View testID="batch" onPress={() => ref?.edit([
    {range:{start:{line:0,column:0},end:{line:0,column:1}},text:"hello"},
    {range:{start:{line:1,column:0},end:{line:1,column:1}},text:"line"},
  ])}/>
  <View testID="check" onPress={async () => {
    if (!ref) return read.set("released");
    const p = await ref.offsetToPosition(4);
    read.set([await ref.selectedText(),p.line,p.column,await ref.positionToOffset(p),await ref.canUndo(),await ref.canRedo()].join("/"));
  }}/>
  <View testID="undo" onPress={() => ref?.run("undo")} />
  <View testID="redo" onPress={() => ref?.run("redo")} />
  <View testID="lock" onPress={() => readonly.set(true)} />
  <View testID="external" onPress={() => value.set("new\r\nbody")} />
  <View testID="close" onPress={() => shown.set(false)} />
</View>);
