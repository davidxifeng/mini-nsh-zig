import { host, mount, signal, View, Text } from "nsh";
const state = signal(String(host.params.title));
const status = signal("start");
const stop = host.on<string>("title", data => state.set(data));
async function check() {
  if (host.params !== host.params) throw Error("identity");
  const denied = await host.call("files").catch(e => e);
  if (denied.code !== "ERR_ACCESS_DENIED" || denied.permission !== "host" || denied.resource !== "files") throw Error("denied");
  if (host.available()) {
    let refused=false;
    try { host.post("notAllowed"); } catch (e:any) {
      refused=e.code==="ERR_ACCESS_DENIED" && e.permission==="host" && e.resource==="notAllowed";
    }
    if (!refused) throw Error("post grant");
    const result = await host.call<{reply: string}>("settings", { ids: [1, null], source: "日記" });
    host.post("ui.ready", { done: true });
    const missing = await host.call("ui.unknown").catch(e => e.code);
    if (missing !== "ERR_NSH_HOST_ERROR") throw Error("unknown handler");
    status.set(result.reply);
    return;
  }
  const fail = await host.call("settings", {}).catch(e => e.code);
  if (fail !== "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM") throw Error("missing");
  if (!(await host.call("..").catch(e => e instanceof TypeError))) throw Error("bad name");
  if (!(await host.call("settings", {}, {timeout: -1}).catch(e => e instanceof RangeError))) throw Error("bad timeout");
  host.post("ui.ready");
  host.post("notAllowed");
  const cycle:any={};
  cycle.self=cycle;
  try { host.post("ui.ready",cycle); }
  catch (e) { if (e instanceof TypeError) status.set("checked"); }
}
check();
function listen() {
  stop();
  host.on<{name: string}>("open", value => { if (value.name==="old") throw Error("stale platform event"); state.set("open " + value.name); });
}
mount(() => <View testID="listen" onPress={listen}>
  <Text>{state()}</Text><Text>{status()}</Text>
</View>);
