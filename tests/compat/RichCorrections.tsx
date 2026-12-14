import { mount, Text, View } from "nsh";
import { createRichEditor, RichEditor, setTextSelection } from "nsh/base";
const doc = createRichEditor({content:[{type:"paragraph",content:[{type:"text",text:"A"}]},
  {type:"codeBlock",content:[{type:"text",text:"b"}]}]});
mount(() => <View style={{flex:1}}>
  <RichEditor testID="doc" editor={doc} autoCorrect/>
  <View testID="code" onPress={()=>doc.run(setTextSelection(4))}><Text>Code</Text></View>
  <View testID="prose" onPress={()=>doc.run(setTextSelection(1))}><Text>Prose</Text></View>
</View>);
