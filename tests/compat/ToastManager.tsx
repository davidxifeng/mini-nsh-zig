import { mount, Text, View, signal } from "nsh";
import { ToastManager } from "nsh/base";

const manager = new ToastManager({duration:100,exitDuration:50});
const message = signal("ready");
const snapshot = {n:1};
manager.push("a",snapshot);
snapshot.n = 2;
manager.push("b",snapshot,{timeout:20});
manager.push("c",{n:3},{timeout:Infinity});
snapshot.n = 3;
function advance(paused:boolean) {
  const a = manager.advance(paused);
  const removed = a.removed.map(e=>e.id+"="+(e.value as {n:number}).n).join(",");
  message.set(String(a.changed)+" +"+a.presented.join("")+" -"+a.ending.join("")+" removed "+removed+" count "+manager.len());
}
mount(() => <View>
  <Text onPress={() => advance(false)}>Step</Text>
  <Text onPress={() => advance(true)}>Pause</Text>
  <Text onPress={() => {
    if (!manager.dismiss("a") || manager.dismiss("a")) throw Error("duplicate dismissal");
    const entries = manager.visible(1);
    (entries[0].value as {n:number}).n = 100;
    const old = manager.push("a",{n:4}) as {n:number};
    message.set("Limited " + entries.map(e=>e.id).join("") + " old "+old.n + " order "+manager.entries().map(e=>e.id).join(""));
  }}>Replace</Text>
  <Text onPress={() => message.set("All "+manager.dismissAll().join("")+" ending "+manager.visible(0).length)}>Close</Text>
  <Text>{message()}</Text>
</View>);
