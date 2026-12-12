import { mount, signal, View, Text } from "nsh";
import { Menu } from "nsh/desktop";

const log = signal("start");
const note = (event:string) => log.update(s => s + " " + event);
function show(id:string) {
  Menu.popup([null, false, undefined,
    {label:"Open "+id, onSelect:() => note("open"+id)},
    {type:"separator"},
    {label:"Folder",submenu:[
      {label:"Locked",disabled:true,onSelect:() => note("bad")},
      {label:"Other",checked:true,onSelect:() => { note("next"); show("2"); }}
    ]}
  ],{x:20,y:45}).then(() => note("close"+id));
}
function invalid() {
  Menu.popup([{label:"Bad",shortcut:"mod++"}]).catch(() => note("error"));
}
Menu.setApplicationMenu([{label:"App",submenu:[{label:"Open",onSelect:() => note("app")}]}]);
mount(() => <View>
  <Text>{log()}</Text>
  <Text onPress={() => show("1")}>First</Text>
  <Text onPress={() => show("2")}>Second</Text>
  <Text onPress={invalid}>Invalid</Text>
  <Text onPress={() => Menu.perform("copy")}>Copy</Text>
  <Text onPress={() => Menu.popup([]).then(() => note("empty"))}>Empty</Text>
</View>);
