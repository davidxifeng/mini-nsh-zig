import { mount, View, Text, signal } from "nsh";
import { Tray, type TrayOptions, Menu } from "nsh/desktop";
import leaf from "./Leaf.svg";

const log = signal("app");
const record = (name:string) => log.update(t => t+" "+name);
const icon = "data:image/svg+xml;utf8,"+encodeURIComponent(
  '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><path d="M0 0L8 16L16 0Z"/></svg>');
function configure(n:number) {
  const options:TrayOptions = {
    title: [{text:"🌸"},{text:String(n),color:"#ae1858"}],
    titlePlacement: n === 1 ? "left" : "right",
    icon:n === 1 ? leaf : icon, tooltip:"Demo "+n,
    onClick:e => record(e.bounds === null ? "click"+n : "unexpected"),
    menu:[{label:"Run",icon:leaf,onSelect:() => record("run"+n)},
      {type:"separator"},{label:"Nested",submenu:[
        {label:"Stop",disabled:true},
        {label:"Check",checked:n === 1,onSelect:() => record("check"+n)}
      ]}]
  };
  Tray.set(options);
}
configure(1);
Menu.setApplicationMenu([{label:"File",submenu:[{label:"Star",symbol:"star.fill",onSelect:() => record("star")}]}]);
mount(() => <View>
  <Text>{log()}</Text>
  <Text onPress={() => configure(2)}>Update</Text>
  <Text onPress={() => { configure(1); configure(3); }}>Refresh</Text>
  <Text onPress={() => Tray.set(null)}>Remove</Text>
</View>);
