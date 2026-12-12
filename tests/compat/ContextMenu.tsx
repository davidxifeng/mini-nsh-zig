import { mount, signal, Text, View, type ContextMenuEvent } from "nsh";
import { Menu } from "nsh/desktop";
import { Button } from "nsh/base";

const log = signal("start");
const record = (s:string) => log.update(v => v+" "+s);
function context(e:ContextMenuEvent) {
  const {x,y} = e.position;
  if (e.pointerType !== "mouse" || !e.modifiers.shift || !e.modifiers.control) throw Error("bad modifiers");
  record(x+"/"+y);
  void Menu.popup([{label:"Pick",onSelect:() => record("chosen")}],e.pagePosition);
}
mount(() => <View style={{width:400,height:400,padding:30}}
    onContextMenu={() => record("outer")} onTouchStart={() => record("down")}
    onTouchEnd={() => record("up")}>
  <Button testID="inner" style={{width:120,height:80,padding:10}} onPress={() => record("press")} onContextMenu={context}>
    <View style={{width:40,height:40}}><Text>Item</Text></View>
  </Button>
  <Text>{log()}</Text>
</View>);
