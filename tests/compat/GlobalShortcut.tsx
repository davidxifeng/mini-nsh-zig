import { mount, signal, Text, View } from "nsh";
import { GlobalShortcut } from "nsh/desktop";
const log = signal("app");
const note = (s:string) => log.update(t => t+" "+s);
function register(combo:string,label:string) {
  GlobalShortcut.register(combo,() => note(label)).then(ok => note(ok ? "+"+label : "-"+label));
}
register("mod+shift+k","a");
register("alt+f10","b");
register("f24","unsupported");
mount(() => <View>
  <Text>{log()}</Text>
  <Text onPress={() => register("Command+Shift+K","c")}>Replace</Text>
  <Text onPress={() => GlobalShortcut.unregister("cmd+shift+k")}>Remove</Text>
  <Text onPress={() => GlobalShortcut.unregisterAll()}>Clear</Text>
</View>);
