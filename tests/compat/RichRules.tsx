import { mount, signal, View, Text } from "nsh";
import { createRichEditor, RichEditor, RichEditorPlugin, inputRules, textRule, insertText } from "nsh/base";
const status = signal("-");
const listener = new RichEditorPlugin("palette").captureKeys(["Mod-k"],key => status.set(key));
listener.capturing = true;
const doc = createRichEditor({plugins:[listener,inputRules([textRule("!!$","‼")])]});
const append = new RichEditorPlugin("append").appendTransaction((_,s) =>
  s.doc.content?.[0].content?.[0].text === "x" ? {steps:[{stepType:"replace",from:2,to:2,slice:{content:[{type:"text",text:"!"}]}}]} : null);
const other = createRichEditor({plugins:[append]});
other.run(insertText("x"));
if (other.getText() !== "x!") throw Error("append");
mount(() => <View style={{flex:1}}>
  <RichEditor editor={doc} testID="doc"/>
  <Text>{"Captured "+status()}</Text>
</View>);
