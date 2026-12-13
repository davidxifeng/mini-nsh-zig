import { mount, signal, Text, View } from "nsh";
import { Application, Window } from "nsh/desktop";

const events = signal("ready");
const record = (name:string) => events.update(value => value+" "+name);
// Exercise the legacy close-to-quit route explicitly on macOS.
Application.setQuitMode("lastWindowClosed");
Application.setQuitRequestOptions({mainWindowClose:true});
Application.on("quitRequest", () => record("ask"));
mount(() => <Window id="home" activate={false}>
  <View>
    <Text>{events()}</Text>
    <Window id="confirm" parent="home" kind="dialog" modal activate={false}>
      <Text>Confirm</Text>
    </Window>
    <Window id="panel" kind="panel" activate={false} closeOnEscape onClosePress={() => record("panel")}>
      <View>
        <Text>Panel</Text>
        <Window id="child" parent="panel" kind="dialog" modal activate={false}>
          <Text onPress={() => Window.get("child")?.hide()}>Hide child</Text>
        </Window>
      </View>
    </Window>
    <Window id="other" kind="panel" activate={false} onClosePress={() => record("other")}>
      <Text>Other</Text>
    </Window>
  </View>
</Window>);
