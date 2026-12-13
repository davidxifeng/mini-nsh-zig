import { mount, signal, Text, View, type ContextMenuEvent } from "nsh";
import { ContextMenu, Dialog, MenuItem } from "nsh/base";

const event = signal("none"), dialog = signal(false), disabled = signal(true);
function show(e:ContextMenuEvent) {
  if (e.pointerType !== null || e.modifiers.shift || e.modifiers.control) throw Error("expected no pointer");
  event.set([e.position.x,e.position.y,e.pagePosition.x,e.pagePosition.y].join("/"));
}
mount(() => <View style={{padding:20}}>
  <View testID="area" onContextMenu={show} style={{width:120,height:40}}><Text>Area</Text></View>
  <ContextMenu disabled={disabled()} trigger={<View testID="target" style={{width:90,height:24}}><Text>Target</Text></View>}
    popupStyle={{width:120,height:80}}>
    <MenuItem disabled><Text>Disabled</Text></MenuItem>
    <MenuItem onSelect={() => event.set("selected")}><Text>First action</Text></MenuItem>
  </ContextMenu>
  <Text testID="enable" onPress={() => disabled.set(false)}>Enable</Text>
  <Text testID="modal" onPress={() => dialog.set(true)}>Dialog</Text>
  <Text>{event()}</Text>
  <If when={dialog()}>
    <Dialog animation="none" style={{width:220,height:120,margin:"auto"}} onCancel={() => dialog.set(false)}>
      <ContextMenu trigger={<View testID="inside" style={{height:30}}><Text>Inner</Text></View>}>
        <MenuItem onSelect={() => event.set("inside")}><Text>Inside action</Text></MenuItem>
      </ContextMenu>
    </Dialog>
  </If>
</View>);
