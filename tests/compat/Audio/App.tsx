import { AudioPlayer, Sound, signal, mount, Text, View } from "nsh";

// Mono unsigned 8-bit PCM. Use a subarray so decoder bounds are exercised.
function wav(seconds: number, seed = 128) {
  const samples = 8000 * seconds;
  const bytes = new Uint8Array(samples + 52).subarray(4, samples + 48);
  const view = new DataView(bytes.buffer, bytes.byteOffset);
  view.setUint32(0, 0x52494646);
  view.setUint32(4, 36 + samples, true);
  view.setUint32(8, 0x57415645);
  view.setUint32(12, 0x666d7420);
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, 1, true);
  view.setUint32(24, 8000, true);
  view.setUint32(28, 8000, true);
  view.setUint16(32, 1, true);
  view.setUint16(34, 8, true);
  view.setUint32(36, 0x64617461);
  view.setUint32(40, samples, true);
  bytes.fill(seed, 44);
  return bytes;
}
function url(bytes: Uint8Array) {
  return "data:audio/wav;base64," + (bytes as any).toBase64();
}
function assert(ok: unknown, label: string) {
  if (!ok) throw Error(label);
}
async function rejected(task: Promise<unknown>, code: string) {
  assert(await task.then(() => false, err => err.code === code), code);
}
const status = signal("pending"), events = signal(""), fail = signal("");
const player = new AudioPlayer(url(wav(2)), {volume:0.4});
const snapshot = () => status.set([player.state,player.currentTime,player.duration].join("/"));
player.on("load", ({duration}) => events.set(events() + "L" + duration));
player.on("progress", snapshot);
player.on("buffer", ({buffering}) => events.set(events() + (buffering ? "+" : "-")));
player.on("end", () => events.set(events() + "E"));
const off = player.on("load", () => fail.set("leak"));
off();
async function run() {
  assert(await AudioPlayer.available() && await Sound.available(), "no audio");
  const abandoned = new AudioPlayer(url(wav(2)));
  abandoned.on("load", () => fail.set("leak"));
  abandoned.on("error", () => fail.set("leak"));
  const first = abandoned.play(), second = abandoned.play();
  abandoned.dispose();
  await Promise.all([rejected(first, "ERR_INVALID_STATE"),rejected(second, "ERR_INVALID_STATE")]);
  assert(abandoned.state === "idle", "disposed while decoding");
  const sounds = await Promise.all(Array.from({length:65}, () => Sound.load(wav(1))));
  assert(sounds[0].duration === 1, "duration");
  for (const sound of sounds) { sound.play({rate:2}); sound.stop(); sound.dispose(); }
  await rejected(Sound.load(wav(6)), "ERR_NSH_QUOTA_EXCEEDED");
  await rejected(Sound.load(new Uint8Array(3)), "ERR_AUDIO_DECODE");
  await rejected(Sound.load("file:///outside.wav"), "ERR_ACCESS_DENIED");
  const sound = await Sound.load(url(wav(1)));
  try { sound.play({rate:0}); throw Error("rate"); } catch (err) { assert(err instanceof RangeError,"range"); }
  sound.dispose();
  const shared = new AudioPlayer(url(wav(1)));
  const same = () => {};
  const stops = Array.from({length:64}, () => shared.on("end", same));
  let full = false;
  try { shared.on("end", same); } catch (err) { full = (err as {code?:string}).code === "ERR_NSH_QUOTA_EXCEEDED"; }
  assert(full, "listener quota");
  stops[0](); stops[0]();
  shared.on("end", same);
  shared.dispose();
  assert(player.state === "idle" && Number.isNaN(player.duration) && player.volume === 0.4, "not lazy");
  player.preload();
  await player.play();
  snapshot();
}
const visible = signal(true), ownedTime = signal(0);
const attached = signal(0);
function tick() { attached.update(n => n+1); }
let owned: AudioPlayer;
mount(() => <View>
  <If when={visible()}>{() => {
    player.on("progress", tick);
    const stop = player.on("progress", tick);
    stop();
    owned = new AudioPlayer(url(wav(2)));
    owned.on("progress", ({currentTime}) => ownedTime.set(currentTime));
    void owned.play();
    return <Text>mounted</Text>;
  }}</If>
  <Text>owned {ownedTime()}</Text><Text>attached {attached()}</Text>
  <View testID="unmount" onPress={() => visible.set(false)}/>
  <View testID="inspect" onPress={() => status.set("owner " + owned.state)}/>
  <Text>{status()}</Text><Text>{events()}</Text><Text>{fail()}</Text>
  <View testID="pause" onPress={() => {player.pause();snapshot();}}/>
  <View testID="seek" onPress={() => player.seek(1)}/>
  <View testID="play" onPress={() => {player.rate=2; player.play().then(snapshot);}}/>
  <View testID="loop" onPress={() => {player.loop=true;player.play().then(snapshot);}}/>
  <View testID="dispose" onPress={() => {player.dispose(); snapshot();}}/>
</View>);
run().catch(e => { fail.set(String(e)); throw e; });
