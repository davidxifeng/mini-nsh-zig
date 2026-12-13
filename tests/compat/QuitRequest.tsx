import { mount, signal, Text, View } from "nsh";
import { Application, Window, type QuitRequestOptions } from "nsh/desktop";

const events = signal("ready");
const record = (name:string) => events.update(value => value+" "+name);
const off = Application.on("quitRequest", () => record("ask"));
Application.on("quit", () => record("quit"));
const options: QuitRequestOptions = {mainWindowClose:true,system:true};
// Exercise the legacy close-to-quit route explicitly on macOS.
Application.setQuitMode("lastWindowClosed");
Application.setQuitRequestOptions(options);
mount(() => <Window id="home" activate={false} onClosePress={() => record("guard")}>
  <View>
    <Text>{events()}</Text>
    <Text onPress={() => Application.cancelQuitRequest()}>Cancel</Text>
    <Text onPress={() => Application.quit()}>Approve</Text>
    <Text onPress={() => Application.setQuitRequestOptions({})}>Reset</Text>
    <Text onPress={() => Application.setQuitMode("explicit")}>Retain</Text>
    <Text onPress={() => Window.get("home")?.set({closeOnPress:false})}>Guard</Text>
    <Text onPress={() => off()}>Remove</Text>
  </View>
</Window>);
