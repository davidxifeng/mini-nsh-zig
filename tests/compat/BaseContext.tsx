import { mount, signal, Text, View } from "nsh";
import { ContextMenu, MenuItem, Submenu } from "nsh/base";

const shown = signal(false), log = signal("start"), position = signal("none");
const note = (event:string) => log.update(prev => prev+" "+event);
mount(() => <View style={{width:400,height:400}}>
  <ContextMenu trigger={<View testID="surface" onPress={() => note("primary")} style={{height:60}}><Text>Area</Text></View>}
    offset={3} margin={9} popupStyle={{width:90,height:60}}
    onPosition={({bounds,placement}) => position.set(placement+" "+bounds.origin.x+" "+bounds.origin.y)}
    onOpenChange={({reason}) => note(reason)} onOpen={() => note("open")} onClose={() => note("close")}
    onCancel={() => note("cancel")}>
    <MenuItem onSelect={() => note("copy")} style={{height:30}}><Text>Copy</Text></MenuItem>
    <Submenu trigger={<View testID="send" style={{height:30}}><Text>Send</Text></View>}>
      <MenuItem onSelect={() => note("mail")}><Text>Mail</Text></MenuItem>
    </Submenu>
  </ContextMenu>
  <ContextMenu open={shown()} onOpenChange={({open}) => shown.set(open)} popupStyle={{width:90,height:60}}
    trigger={<View testID="second" style={{height:30,width:120}}><Text>Second</Text></View>}>
    <MenuItem disabled><Text>Blocked</Text></MenuItem>
    <MenuItem onSelect={() => note("paste")}><Text>Paste</Text></MenuItem>
  </ContextMenu>
  <Text testID="open" onPress={() => shown.set(true)}>Open menu</Text>
  <Text>{position()}</Text>
  <Text>{log()}</Text>
</View>);
