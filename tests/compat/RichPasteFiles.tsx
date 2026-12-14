import {mount, signal, Text, View} from "nsh";
import {RichEditor, createRichEditor, type RichEditorPastedFiles} from "nsh/base";

const doc = createRichEditor({content:"draft"});
const report = signal("idle"), locked = signal(false), enabled = signal(true), limit = signal(4);
let pending:RichEditorPastedFiles | undefined;
let count=0;
function pasted({paste}:{paste:RichEditorPastedFiles}) {
  pending=paste;
  const f=paste.files[0], big=paste.tooLarge[0];
  report.set([++count,paste.text,paste.html,paste.uris.join(","),paste.files.length,
    f?.name,f?.mime,paste.tooLarge.length,big?.name,big?.mime,big?.size,doc.getText()].join("|"));
}
mount(() => <View>
  <RichEditor testID="doc" editor={doc} style={{height:120}} editable={!locked()}
    pasteMaxSize={limit()} onPasteFiles={enabled() ? pasted : undefined}/>
  <Text>{report()}</Text>
  <View testID="bytes" onPress={() => {
    const data=pending!.files[0].data;
    report.set((data instanceof Uint8Array)+":"+data.join(","));
  }}/>
  <View testID="zero" onPress={()=>limit.set(0)}/>
  <View testID="lock" onPress={()=>locked.set(!locked())}/>
  <View testID="toggle" onPress={()=>enabled.set(!enabled())}/>
  <View testID="read" onPress={()=>report.set(count+"/"+doc.getText())}/>
</View>);
