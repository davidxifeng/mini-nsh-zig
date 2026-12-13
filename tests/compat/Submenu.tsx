import { mount, signal, Text, View } from "nsh";
import { Menu, MenuItem, Submenu, type OpenChangeReason } from "nsh/base";

const log = signal("start"), tools = signal(false), allow = signal(false);
const record = (value:string) => log.update(text => text+" "+value);
const change = (id:string) => (e:{open:boolean;reason:OpenChangeReason}) => {
  record(id+(e.open ? "+" : "-")+e.reason);
  if (id === "T" && allow()) tools.set(e.open);
};
const row = {width:120,height:32};
mount(() => <View style={{width:600,height:400}}>
  <Menu trigger={<View testID="file" style={row}><Text>File</Text></View>}
    popupStyle={{width:120}} onOpenChange={change("M")}>
    <MenuItem testID="new" style={row} onSelect={() => record("new")}><Text>New</Text></MenuItem>
    <Submenu trigger={<View testID="share" style={row}><Text>Share</Text></View>} offset={4} onOpenChange={change("S")}>
      <MenuItem disabled style={row}><Text>Hidden</Text></MenuItem>
      <MenuItem testID="mail" style={row} focusStyle={{backgroundColor:"#f00"}} onSelect={() => record("mail")}><Text>Mail</Text></MenuItem>
      <Submenu trigger={<View testID="more" style={row}><Text>More</Text></View>} onOpenChange={change("D")}>
        <MenuItem style={row} onSelect={() => record("copy")}><Text>Copy</Text></MenuItem>
      </Submenu>
    </Submenu>
    <Submenu disabled trigger={<View style={row}><Text>Disabled</Text></View>}>
      <MenuItem><Text>Locked</Text></MenuItem>
    </Submenu>
    <Submenu open={tools()} trigger={<View testID="tools" style={row}><Text>Tools</Text></View>} onOpenChange={change("T")}>
      <MenuItem style={row} onSelect={() => record("edit")}><Text>Edit</Text></MenuItem>
    </Submenu>
  </Menu>
  <Text testID="allow" onPress={() => allow.set(true)}>Allow</Text>
  <Text>{log()}</Text>
</View>);
