import { mount, signal, effect, computed, cleanup, View, Text, type Signal } from "nsh";

const visible = signal(true);
const tick = signal(0);
const status = signal("ready");
let mounts = 0, drops = 0, reads = 0;
let current: Signal<number>;

function Child() {
  const value = signal(++mounts);
  current = value;
  const result = computed(() => value() + tick());
  effect(() => { result(); reads++; });
  cleanup(() => { drops++; });
  return <Text>value {result()}</Text>;
}

function cycle() {
  let old: Signal<number> | null = current;
  const staleSet = old.set, staleUpdate = old.update;
  for (let i = 0; i < 256; i++) {
    visible.set(false);
    visible.set(true);
  }
  // The old wrapper survives slot reuse. Its writes and finalizer must
  // never touch the new branch, even when the setters escape separately.
  staleSet(-1);
  staleUpdate(() => -2);
  if (current() !== mounts || old === current) throw Error("stale setter");
  old = null;
  staleSet(-3);
  current.set(1000);
  tick.update(n => n + 1);
  status.set([mounts, drops, reads].join("/"));
}

mount(() => <View>
  <If when={visible()}><Child /></If>
  <View testID="cycle" onPress={cycle}><Text>{status()}</Text></View>
</View>);
