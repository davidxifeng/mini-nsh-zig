import { mount, Text, View, signal } from "nsh";
import { Editor, type EditorRef, type EditorSearch } from "nsh/base";

const query = signal<EditorSearch>({query:"fé",wholeWord:true});
const stats = signal(""), replaced = signal(0), asked = signal("");
let editor!: EditorRef;
mount(() => <View>
  <Editor ref={r => { if(r) editor=r; }} testID="code" style={{height:120,width:340}}
    defaultValue={"🍎 FÉ fé fête\nfé 12 and 34"} search={query()}
    onFindWithSelection={e => asked.set(e.query)}
    onSearchChange={({result:r}) => stats.set(r.error ? "invalid" : r.count+"/"+r.current)} />
  <Text>{stats()}</Text><Text>replaced {replaced()}</Text><Text>query {asked()}</Text>
  <View testID="next" onPress={() => editor.run("findNext")} />
  <View testID="prev" onPress={() => editor.run("findPrevious")} />
  <View testID="ask" onPress={() => editor.run("findWithSelection")} />
  <View testID="one" onPress={() => editor.replace("Q")} />
  <View testID="digits" onPress={() => query.set({query:"(?<first>[0-9])([0-9])",regex:true})} />
  <View testID="all" onPress={async () => replaced.set((await editor.replaceAll("$2-$first")).count)} />
  <View testID="undo" onPress={() => editor.run("undo")} />
  <View testID="bad" onPress={() => query.set({query:"[",regex:true})} />
  <View testID="scope" onPress={() => query.set({query:"fé",inSelection:true,caseSensitive:true})} />
  <View testID="cut" onPress={() => editor.run("cut")} />
  <View testID="paste" onPress={() => editor.run("paste")} />
  <View testID="copy" onPress={() => editor.run("copy")} />
</View>);
