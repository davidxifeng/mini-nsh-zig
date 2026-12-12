// The harness edits this dependency in an isolated copy of the project.
import { revision } from "./revision";
import { cleanup, host, mount, signal, Storage, Text, View } from "nsh";
import { SettingsWindow, Vault } from "stoatmd/native";

const label = signal("starting");

function serve() {
  if (!SettingsWindow.isOpen()) return;
  for (const {id, data} of SettingsWindow.takeRequests()) {
    const request = JSON.parse(data);
    SettingsWindow.reply(id, JSON.stringify({ revision, count: request.count }), null);
  }
  setTimeout(serve, 10);
}

async function ping(vault: Vault, count: number) {
  const note = await vault.readAsync("watch.md");
  if (note.content !== "桜") throw Error("unexpected vault content");
  const reply = await host.call<{ revision: string; count: number }>("settings", { count });
  if (reply.revision !== revision || reply.count !== count) throw Error("mixed application versions");
  label.set(revision + " " + count);
  await Storage.setItem("receipt", label());
  if (revision === "finish" && count === 3) SettingsWindow.close();
  else setTimeout(() => ping(vault, count + 1), 25);
}

mount(() => {
  cleanup(() => SettingsWindow.close());
  if (host.params.settingsWindow) {
    const state = host.params.state as { revision: string; vault: string };
    const vault = Vault.open(state.vault);
    if (revision === "bad-child") {
      // Reject while native pollers still have callbacks for this generation.
      for (let i = 0; i < 16; i++) void vault.readAsync("watch.md");
      SettingsWindow.close();
      throw Error("rejected child revision");
    }
    if (state.revision !== revision) throw Error("stale settings state");
    void ping(vault, 1);
  } else if (host.params.pairedSmoke) {
    SettingsWindow.open("Preferences", JSON.stringify({revision, vault: host.params.vault}));
    if (revision === "bad-parent") throw Error("rejected parent revision");
    setTimeout(serve, 10);
  }
  return <View><Text>{label()}</Text></View>;
});
