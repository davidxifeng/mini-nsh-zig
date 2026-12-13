import { keymap, mount, signal, Text, View } from "nsh";
import { Menu, MenuItem, MenuSeparator } from "nsh/base";

const log = signal("ready");
const note = (value:string) => log.update(prev => prev+" "+value);
const order = signal(["File","Folder","Find"]);
const label = signal("  Action");
keymap.bind("f", () => note("outer"));

mount(() => <View style={{width:400,height:400}}>
  <Menu trigger={<View testID="menu"><Text>Menu</Text></View>} popupStyle={{width:200}}>
    <MenuItem disabled onSelect={() => note("disabled")}><Text>First</Text></MenuItem>
    <MenuItem style={{display:"none"}} onSelect={() => note("hidden")}><Text>From</Text></MenuItem>
    <MenuSeparator/>
    <Each of={order()}>{item =>
      <MenuItem onSelect={() => note(item())} closeOnSelect={false}><Text>{item()}</Text></MenuItem>
    }</Each>
    <MenuItem onSelect={() => note("new")} closeOnSelect={false}><Text>New Document</Text></MenuItem>
    <MenuItem onSelect={() => note("split")} closeOnSelect={false}>
      <View><Text>  Ne</Text><Text>w Folder</Text></View>
    </MenuItem>
    <MenuItem accessibilityLabel={label()} onSelect={() => note("label")}><Text>File icon</Text></MenuItem>
    <MenuItem onSelect={() => note("digit")}><Text>2 windows</Text></MenuItem>
  </Menu>
  <Text testID="change" onPress={() => { order.set(["Find","Folder","File"]); label.set("Zoom"); }}>Change</Text>
  <Text>{log()}</Text>
</View>);
