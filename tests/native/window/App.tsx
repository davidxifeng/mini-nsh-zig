import { AudioPlayer, host, mount, Storage, Text, View } from "nsh";
import { currentWindow } from "nsh/desktop";
import { SettingsWindow } from "stoatmd/native";

// Both VMs use the same archive. Closing is the final acknowledgement only
// after a real cross-thread storage notification, call, error and state push.
async function settings(close: () => void) {
  if (await AudioPlayer.available()) throw Error("audio enabled in threaded smoke test");
  if (host.params.state !== "start") throw Error("initial state");
  const changes: string[] = [];
  Storage.on("change", ({key, value}) => changes.push(key + "=" + value));
  let state = "";
  host.on<string>("state", data => { state = data; });
  const result = await host.call<string>("settings", "桜");
  if (result !== "saved" || changes.join() !== "key=桜" || await Storage.getItem("key") !== "桜")
    throw Error("missing shared update");
  const error = await host.call("settings", "reject").catch(e => e.message);
  if (error !== "test rejection" || String(state) !== "done") throw Error("missing state or error");
  close();
}

async function drain() {
  for (const { id, data } of SettingsWindow.takeRequests()) {
    if (JSON.parse(data) === "桜") {
      await Storage.setItem("key", "桜");
      SettingsWindow.reply(id, JSON.stringify("saved"), null);
    } else {
      SettingsWindow.publish(JSON.stringify("done"));
      SettingsWindow.reply(id, "null", "test rejection");
    }
  }
  if (SettingsWindow.isOpen()) setTimeout(drain, 5);
}

mount(() => {
  if (host.params.settingsWindow) {
    const child = currentWindow();
    void settings(() => child.close());
  } else if (host.params.pairedSmoke) {
    SettingsWindow.open("Preferences", JSON.stringify("start"));
    setTimeout(drain, 5);
  }
  return <View><Text>{host.params.settingsWindow ? "Child" : "Parent"}</Text></View>;
});
