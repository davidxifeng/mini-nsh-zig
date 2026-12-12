import { effect, mount, signal, Text, View, Input } from "nsh";
import { Menu, type MenuItem } from "nsh/desktop";

const history = signal("log");
const mark = (name:string) => history.update(s => s + " " + name);
const checked = signal(false), version = signal(1), active = signal(true);
const validate = () => {
  let failures = 0;
  const loop:MenuItem[] = [];
  loop.push({label:"Loop",submenu:loop});
  for (const invalid of [loop,[{}],[{role:"invalid"}],[{label:"Oops",shortcut:"wrong+n"}],
                        [{label:"Bad",when:"maybe"}],[{submenu:[]}],42]) {
    try { Menu.setApplicationMenu(invalid as any); } catch { failures++; }
  }
  mark(String(failures));
};
mount(() => {
  effect(() => {
    if (!active()) { Menu.setApplicationMenu(null); return; }
    const id = version();
    const items:MenuItem[] = [
      {label:"About",role:"about"},
      {label:"Quit",role:"quit",onSelect:() => mark("bad")},
      {role:"hideOthers",label:"Hide others"},
    ];
    Menu.setApplicationMenu([
      {label:"Demo",submenu:items},
      {label:"File",submenu:[
        {label:"New",shortcut:"mod+n",symbol:"plus",onSelect:() => mark("v"+id)},
        {label:"View",inline:true,submenu:[
          {label:"Visible",checked:checked(),shortcut:"mod+shift+v",onSelect:() => checked.set(!checked())},
          {label:"Never",disabled:true,shortcut:"mod+l",onSelect:() => mark("bad")}
        ]},
        {type:"separator"},
        {label:"Nested",submenu:[{label:"Format",when:"auto",shortcut:"mod+b",onSelect:() => mark("format")}]},
        {label:"Blocked",disabled:true,submenu:[{label:"Bad",shortcut:"mod+f",onSelect:() => mark("bad")}]}
      ]},
      {label:"Edit",submenu:[
        {role:"copy"}, {role:"redo"}, {role:"paste"},
        {label:"Back",shortcut:"backspace",when:"auto",onSelect:() => mark("back")}
      ]},
    ]);
  });
  return <View>
    <Input testID="edit" />
    <Text>{history()}</Text>
    <Text testID="swap" onPress={() => version.update(v => v+1)}>Swap</Text>
    <Text testID="toggle" onPress={() => active.set(!active())}>Toggle</Text>
    <Text testID="invalid" onPress={validate}>Validate</Text>
  </View>;
});
