import { mount, signal, Text, View } from "nsh";
import { Application, Window, type CloseReason, type WindowCloseCause } from "nsh/desktop";

const events = signal("ready");
const record = (name: string) => events.update(value => value+" "+name);
const allowed = signal(false);
const panel = signal(true);
const guard = signal(true);
Application.setQuitMode("explicit");
Application.on("lastWindowClosed", () => record("last"));

function pressed({reason}: {reason: CloseReason}) {
  record(reason + (Window.get("home")?.state()?.visible ? "-shown" : "-hidden"));
  // Policy changes apply only to subsequent presses.
  allowed.set(!allowed());
}

function closed({reason}: {reason: WindowCloseCause}) {
  record(reason);
  panel.set(false);
}

mount(() => <Window id="home" activate={false} closeOnPress={allowed()} onClosePress={pressed}>
  <View>
    <Text>{events()}</Text>
    <Text onPress={() => panel.set(true)}>Open panel</Text>
    <Text onPress={() => Window.get("home")?.show()}>Restore</Text>
    <Text onPress={() => Window.get("home")?.close()}>Force</Text>
    <Window id="tools" open={panel()} parent="home" kind="panel" activate={false}
      closeOnPress={!guard()} onOpenChange={closed}
      onClosePress={event => { record("tools-"+event.reason); guard.set(false); }}>
      <Text>Tools</Text>
    </Window>
  </View>
</Window>);
