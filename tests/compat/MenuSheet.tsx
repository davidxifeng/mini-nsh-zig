import { mount, Text, View, signal } from "nsh";
import { Menu, MenuItem, Submenu, ContextMenu, type MenuPresentation } from "nsh/base";

const mode = signal<MenuPresentation>("sheet");
const reason = signal("none");
mount(() => <View>
  <Menu presentation={mode()} grabber grabberContent={<Text>Grip</Text>}
    trigger={<View><Text>Options</Text></View>} onOpenChange={e=>reason.set(e.reason)}>
    <MenuItem><Text>First</Text></MenuItem>
    <Submenu trigger={<View><Text>Next</Text></View>} back={<View><Text>Previous</Text></View>}>
      <MenuItem><Text>Second</Text></MenuItem>
    </Submenu>
  </Menu>
  <ContextMenu presentation="sheet" grabber grabberContent={<Text>Context grip</Text>}
    trigger={<View testID="context" style={{height:30}}><Text>Notes</Text></View>}>
    <MenuItem><Text>Delete</Text></MenuItem>
  </ContextMenu>
  <View testID="change" onPress={() => mode.set("popover")}/>
  <Text>{reason()}</Text>
</View>);
