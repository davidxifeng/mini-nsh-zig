import { AudioPlayer, Sound, signal, mount, Text } from "nsh";

const result = signal("pending");
mount(() => <Text>{result()}</Text>);
const source = "file:///denied.wav";
async function check() {
  if (await Sound.available() || await AudioPlayer.available()) throw Error("unexpected audio");
  let count = 0;
  for (const op of [() => Sound.load(source), () => new AudioPlayer(source)]) {
    try { await op(); } catch (err: any) {
      if (err.code === "ERR_ACCESS_DENIED" && err.permission === "audio" && err.resource === source) count++;
    }
  }
  result.set("denied " + count);
}
check();
