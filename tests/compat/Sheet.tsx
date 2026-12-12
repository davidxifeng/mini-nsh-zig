import { mount, View, Text, signal } from "nsh";
import { Sheet, type Placement } from "nsh/base";

const open = signal(false), keep = signal(true), side = signal<Placement>("right");
const note = signal("none"), life = signal("idle"), attempts = signal(0);
function Body() {
  const count = signal(0);
  return <Text testID="count" onPress={() => count.update(n => n+1)}>Count {count()}</Text>;
}
mount(() => <View>
  <Text testID="open" onPress={() => open.set(true)}>Open</Text>
  <Text testID="hide" onPress={() => open.set(false)}>Hide</Text>
  <Text testID="allow" onPress={() => keep.set(false)}>Allow</Text>
  <Text testID="top" onPress={() => side.set("top")}>Top</Text>
  <Text testID="bottom" onPress={() => side.set("bottom")}>Bottom</Text>
  <Text testID="left" onPress={() => side.set("left")}>Left</Text>
  <Text>{life()} {note()} {attempts()}</Text>
  <Sheet defaultOpen popupStyle={{height:50}} closeOnBackdropPress={false} backdropTestID="guard">
    <Text>Guarded</Text>
  </Sheet>
  <Sheet open={open()} side={side()} testID="panel" accessibilityLabel="Settings" backdropTestID="shade"
    onOpenChange={e => {note.set(e.reason); if (!keep()) open.set(e.open);}}
    onOpen={() => life.set("entered")} onClose={() => life.set("closed")}
    onCancel={() => attempts.update(n => n+1)} closeOnEscape={!keep()} closeOnSwipe
    popupClass="bg-[#abcdef]" backdropClass="bg-[#111111]" backdropStyle={{opacity:0.75}}
    popupStyle={side() === "left" || side() === "right" ? {width:240} : {height:150}}
    footer={<View testID="foot" style={{height:30}}><Text>Footer</Text></View>}>
    <Body/>
  </Sheet>
</View>);
