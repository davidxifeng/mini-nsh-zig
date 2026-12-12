import { View, Text, List, mount, signal } from "nsh";
import { Editor, type EditorRef } from "nsh/base";
import {
  setSyncMode, setEditorViewHeight, setHiddenViewHeight, attachEditor, attachHiddenEditor,
  attachPreview, handlePreviewScroll, scrollSyncSnapshot, scrollEditorToLine, scrollPreviewToIndex,
} from "./scrollSync";
import { editorLineHeight } from "./typography";

setSyncMode("split");
let document!: EditorRef;
const result = signal("");
const text = Array.from({length:30}, () => "a").join("\n");
mount(() => <View>
  <Editor testID="body" scrollBeyondLastLine={false} style={{width:240,height:120}} softWrap
    ref={r => {if (r) document = r; attachEditor(r);}}
    onLayout={e => setEditorViewHeight(e.bounds.size.height)}
    value={text} lineHeight={editorLineHeight()}/>
  <Editor testID="probe" scrollBeyondLastLine={false} style={{width:240,height:1,opacity:0}} softWrap readOnly
    ref={attachHiddenEditor} onLayout={e => setHiddenViewHeight(e.bounds.size.height)}
    value={text} lineHeight={editorLineHeight()}/>
  <List testID="preview" ref={attachPreview} onScroll={handlePreviewScroll}
    style={{width:240,height:120}} estimatedItemSize={30} each={Array.from({length:44},(_,i) => i)}>
    {i => <View style={{height:30}}><Text>Block {i()}</Text></View>}
  </List>
  <View testID="line" onPress={() => scrollEditorToLine(10)}/>
  <View testID="block" onPress={() => scrollPreviewToIndex(15)}/>
  <View testID="inspect" onPress={async () => {
    const p = await document.scrollOffset();
    const s = scrollSyncSnapshot();
    result.set([s.editorMax,s.previewMax,p.y,s.editorY,s.previewY].join("/"));
  }}/>
  <Text>{result()}</Text>
</View>);
