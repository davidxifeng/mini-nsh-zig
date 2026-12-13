import { mount, signal, View, Text, effect, keyboardFrame, LayoutAnimation } from "nsh";
import { Sheet, type Placement } from "nsh/base";
const side = signal<Placement>("bottom");
mount(() => {
  effect(() => {
    if (keyboardFrame().height === 40) LayoutAnimation.configureNext({duration:100, update:{type:"linear"}});
  });
  return <View>
    <View style={{height:160,paddingBottom:"env(keyboard-inset-height)"}}>
      <View testID="body" style={{flex:1}}/>
    </View>
    <View testID="derived" style={{height:120-keyboardFrame().height}}/>
    <Text testID="top" onPress={() => side.set("top")}>Top</Text>
    <Text testID="side" onPress={() => side.set("left")}>Left</Text>
    <Sheet defaultOpen testID="sheet" side={side()}
      popupStyle={side()==="left" ? {width:140} : {height:380,maxHeight:"95%"}}>
      <View style={{height:120,paddingBottom:"env(keyboard-inset-height)"}}>
        <View testID="inside" style={{flex:1}}/>
      </View>
    </Sheet>
  </View>;
});
