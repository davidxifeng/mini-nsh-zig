import { createText, host, insert } from "nsh";
import { Zig } from "nsh-zig";
import { SakuraNative } from "sakura-native";
import { NedoSim } from "livliv-nsh-native";

function check(ok: unknown, label: string) {
  if (!ok) throw Error(label);
}

// Only inspect idle state. Never open a device, dialog or GPU surface.
check(!SakuraNative.recordingStatus().active, "unexpected recording");
const sim = new NedoSim();
check(sim.info.preset === "cloth", "initial preset");
const info = sim.setPreset("squishy");
check(info.vertexCount > 0 && sim.info.preset === "squishy", "mesh update");
sim.setPlaying(false);
check(!sim.playing(), "pause");
sim.dispose();

check(!Zig.info().loaded && Zig.info().dataDir === host.params.data, "host data");
const loaded = Zig.load(String(host.params.library));
check(loaded.loaded && loaded.abiVersion === 1, "load Zig");
check(JSON.parse(Zig.call("sys.info")).dataDir === host.params.data, "Zig data");
check(JSON.parse(Zig.call("sys.ping")).pong, "Zig ping");
check(Zig.call("sys.echo", "さくら") === "さくら", "Zig UTF-8");
const bytes = new Uint8Array([9, 0, 128, 255, 9]).subarray(1, 4);
Zig.callBytesAsync("sys.echo", bytes).then(result => {
  check(result instanceof Uint8Array && result.join(",") === "0,128,255", "async bytes");
  Zig.unload();
  check(!Zig.info().loaded, "unload Zig");
  insert(1, createText("extensions passed"));
});
