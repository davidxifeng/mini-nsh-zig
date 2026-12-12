import { If, Text, View, host, mount, signal } from "nsh";
import { Zig } from "nsh-zig";
import { SakuraNative } from "sakura-native";
import { SakuraSqliteDb } from "./sqlite";

Zig.load(String(host.params.library));
const db = new SakuraSqliteDb("桜");
const ready = signal(false);
const visible = signal(true);
const events = signal("");
const append = (word: string) => events.update(s => s + word);
const stopAudio = SakuraNative.onAudioEvent(() => append("unexpected audio"));
stopAudio();
stopAudio();
Zig.on("unrelated", () => append("wrong topic"));
Zig.on("*", event => {
  if (!(event.data instanceof Uint8Array) || event.topic !== "sqlite.changed" ||
      !event.text || event.data.length <= event.text.length) throw Error("bad native event");
  append(JSON.parse(event.text).table);
});
const once = db.onChanged(() => {
  append("!");
  once();
  once();
});

function Watcher() {
  // Owned by the conditional branch. Its unsubscribe function is deliberately
  // discarded, so unmounting must be sufficient to stop the subscription.
  db.onChanged(() => append("+"));
  return <Text>Watching</Text>;
}

db.ensureOpen({path: ":memory:"}).then(() => {
  return db.exec("create table notes (id integer primary key)");
}).then(() => ready.set(true));
let writes = 0;
function write() {
  db.exec("insert into notes default values", [], {emitTable: String(++writes)});
}

mount(() => (
  <View>
    <If when={visible()}><Watcher /></If>
    <Text>{ready() ? "Ready" : "Opening"}</Text>
    <Text>Events {events()}</Text>
    <View testID="write" onPress={write}><Text>Write</Text></View>
    <View testID="toggle" onPress={() => visible.set(!visible())}><Text>Toggle</Text></View>
  </View>
));
