import { View, Text, signal, mount, cleanup, effect } from "nsh";

const log = signal("");
const query = signal("old");
const record = (s: string) => log.set(log() + s);
const fail = () => { throw new Error("cancelled callback ran"); };
clearTimeout(setTimeout(fail, 7));
clearInterval(setInterval(fail, 1));
setTimeout(fail, Number.MAX_VALUE);
const same = setTimeout((a, b) => {
  record(a + b);
  queueMicrotask(() => record("m"));
}, 5, "A", "B");
setTimeout(() => record("C"), 5);
let ticks = 0;
const id = setInterval(() => {
  record("i");
  if (++ticks === 2) clearInterval(id);
}, 10);
effect(() => {
  const text = query();
  const task = setTimeout(() => record(text), 20);
  cleanup(() => clearTimeout(task));
});
let frameTime = 0;
requestAnimationFrame(time => {
  frameTime = time;
  cancelAnimationFrame(cancelled);
  requestAnimationFrame(next => record(next > time ? "2" : "!"));
});
const cancelled = requestAnimationFrame(fail);
requestAnimationFrame(time => record(frameTime === time && time === performance.now() ? "1" : "!"));
mount(() => <View testID="edit" onPress={() => query.set("new")}><Text>Log {log()}</Text></View>);
