import { View, Text, mount, signal } from "nsh";
import { RichImage, RichEditor, createRichEditor, history } from "nsh/base";

const tall = signal(true);
const image = RichImage.extend({
  addNodeView: () => ({node}) => <View testID="figure" style={{width:90,height:tall() ? 90 : 20}}>
    <Text>{node.attrs.alt + "/" + node.attrs.src}</Text>
  </View>
});
const session = createRichEditor({extensions:[image],plugins:[history({})],content:"![Fig](a.png)\n\ntail",format:"markdown"});
const status = signal("");
mount(() => <View style={{flex:1}}>
  <RichEditor testID="rich" editor={session}/>
  <View testID="resize" onPress={() => tall.set(!tall())}><Text>Resize</Text></View>
  <View testID="measure" onPress={() => status.set("at50 " + session.posAtCoords({x:0,y:50}))}>
    <Text>{status()}</Text>
  </View>
</View>);
