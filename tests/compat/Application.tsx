import { mount, signal, Text, View } from "nsh";
import { Application, currentWindow, Window } from "nsh/desktop";

const log = signal("app");
const record = (event:string) => log.update(s => s+" "+event);
Application.setQuitMode("explicit");
Application.on("lastWindowClosed", () => record("closed"));
Application.on("openFiles", e => record(e.paths.join("|")));
Application.on("quit", () => record("quit"));
const cancel = Application.on("quitRequest", () => record("ask"));
const off = Application.on("reopen", () => {
  record("reopen");
  Window.get("main")?.show();
  currentWindow().focus();
});
mount(() => <View>
  <Text>{log()}</Text>
  <Text onPress={() => currentWindow().hide()}>Hide</Text>
  <Text onPress={() => currentWindow().show()}>Show</Text>
  <Text onPress={() => {
    cancel(); cancel(); off();
    Application.setQuitMode("platform");
  }}>Unsubscribe</Text>
</View>);
