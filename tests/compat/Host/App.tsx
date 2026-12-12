import { host, mount, signal, View, Text } from "nsh";
const state = signal(String(host.params.title));
const status = signal("start");
const stop = host.on<string>("title", data => state.set(data));
async function check() {
  if (host.available() || host.params !== host.params) throw Error("identity");
  const denied = await host.call("files").catch(e => e);
  if (denied.code !== "ERR_ACCESS_DENIED" || denied.permission !== "host" || denied.resource !== "files") throw Error("denied");
  const fail = await host.call("settings", {}).catch(e => e.code);
  if (fail !== "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM") throw Error("missing");
  if (!(await host.call("..").catch(e => e instanceof TypeError))) throw Error("bad name");
  if (!(await host.call("settings", {}, {timeout: -1}).catch(e => e instanceof RangeError))) throw Error("bad timeout");
  host.post("ui.ready");
  try { host.post("notAllowed"); } catch (e: any) {
    if (e.code === "ERR_ACCESS_DENIED") status.set("checked");
  }
}
check();
function listen() {
  stop();
  host.on<{name: string}>("open", value => state.set("open " + value.name));
}
mount(() => <View testID="listen" onPress={listen}>
  <Text>{state()}</Text><Text>{status()}</Text>
</View>);
