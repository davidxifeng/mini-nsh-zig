import {mount, signal, Text, View} from "nsh";
import {Application, GlobalShortcut, Tray, Window} from "nsh/desktop";

// This project grants secondary panels, but not control over the host.
const status = signal("pending");
function attempt() {
  Application.setQuitMode("lastWindowClosed");
  Tray.set({title:[{text:"Denied"}]});
  GlobalShortcut.register("ctrl+alt+k", () => {}).then(ok => status.set(ok ? "registered" : "denied"));
  const main = Window.get("main")!;
  Window.open(() => <Text>Child</Text>, {id:"detail",kind:"panel",parent:main});
  main.close();
  Application.quit();
}
mount(() => <Window id="main"><View>
  <Text onPress={attempt}>Attempt</Text>
  <Text>{status()}</Text>
</View></Window>);
