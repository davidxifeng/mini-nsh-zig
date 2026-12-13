import { mount, signal, Text, View } from "nsh";
import { Application } from "nsh/desktop";

const status = signal("ready");
Application.on("quit", async () => {
  status.set(status() === "ready" ? "cleaning" : "duplicate");
  await new Promise<void>(resolve => setTimeout(resolve,40));
  status.set("done");
});
mount(() => <View>
  <Text>{status()}</Text>
  <Text onPress={() => { Application.restart(); Application.restart(); }}>Restart</Text>
</View>);
