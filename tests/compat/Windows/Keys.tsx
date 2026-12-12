import { keymap, mount, signal, Text, View, Input, effect } from "nsh";
import { Window, currentWindow } from "nsh/desktop";

const log = signal("ready");
const later = signal(false);
const put = (s: string) => log.set(s);
let rejected = false;
try { keymap.bind("mod+o", () => {}, {scope:"window"}); }
catch (error) { rejected = error instanceof TypeError; }
if (!rejected) throw Error("scope window outside a window");

keymap.bind("mod+k", () => put("app fallback"));
keymap.bind("mod+j", () => put("app shared"), {scope:"app"});
function Panel() {
  const panel = currentWindow();
  keymap.bind("mod+k", () => put("panel command"));
  keymap.bind("1", () => put("panel digit"), {scope:"window"});
  keymap.bind("mod+j", () => put("panel shared"), {scope:"app"});
  effect(() => {
    if (later()) keymap.bind("mod+k", () => put("panel override"), {repeat:true});
  });
  return <View testID="panel">
    <Input testID="secondary-field" />
    <Text onPress={() => later.set(!later())}>Toggle override</Text>
    <Text onPress={() => panel.close()}>Close panel</Text>
  </View>;
}
function Page() {
  keymap.bind("mod+k", () => put("main command"), {scope:"window"});
  keymap.bind("1", () => put("main digit"));
  return <View>
    <Text>{log()}</Text>
    <Input testID="main-field" />
    <Text onPress={() => Window.open(Panel,{id:"keys",kind:"panel",activate:false})}>Open panel</Text>
  </View>;
}
mount(() => <Window id="main" activate={false}><Page /></Window>);
