import { mount, signal, Text, View } from "nsh";
import { MenuBar } from "nsh/base";
import { Menu } from "nsh/desktop";

const selected = signal("Ready");
const action = (label: string) => ({label, onSelect: () => selected.set(label)});
function publish() {
  Menu.setApplicationMenu([
    {label:"File", submenu:[action("Open"), {type:"separator"}, {role:"quit"}]},
    {label:"Only", submenu:[{role:"hide"}]},
    {label:"Tools", submenu:[action("Inspect")]},
  ]);
}
function custom() {
  Menu.setApplicationMenu([
    {label:"Demo", submenu:[{role:"about"}, {label:"Preferences", submenu:[action("General")]}]},
    {label:"&编辑", submenu:[action("Change")]},
    {label:"Panels", submenu:[{label:"Actions", submenu:[{role:"zoom", label:"Fit"}]}]},
  ]);
}
mount(() => <View>
  <MenuBar titleClass="text-red-500" />
  <Text onPress={publish}>Publish</Text>
  <Text onPress={custom}>Custom</Text>
  <Text onPress={() => Menu.setApplicationMenu([])}>Empty</Text>
  <Text onPress={() => Menu.setApplicationMenu(null)}>Remove</Text>
  <Text>{selected()}</Text>
</View>);
