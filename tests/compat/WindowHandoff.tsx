import {mount, signal, Text, View} from "nsh";
import {Application, Tray, Window} from "nsh/desktop";

const log = signal("app");
Application.setQuitMode("lastWindowClosed");
Application.on("lastWindowClosed", () => log.update(s => s + " closed"));
Application.on("quit", () => log.update(s => s + " quit"));
Tray.set({title:[{text:"Switch"}], onClick() {
  Window.get("first")?.close();
  Window.open(() => <Text>Second</Text>, {id:"second"});
}});
mount(() => <View>
  <Text>{log()}</Text>
  <Text onPress={() => {
    Window.open(() => <Text>First</Text>, {id:"first"});
    Window.get("main")?.close();
  }}>Begin</Text>
</View>);
