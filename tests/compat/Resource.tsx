import {mount, resource, signal, Text, View} from "nsh";

const route = signal(1), unrelated = signal(0);
const loads = signal(0), aborted = signal(0);
const tasks: Array<{resolve: (s:string) => void, reject: (e:Error) => void}> = [];
const selected = resource(() => Math.abs(route()), (key, info) => {
  unrelated();
  loads.update(n => n+1);
  info.signal.addEventListener("abort", () => aborted.update(n => n+1));
  return new Promise<string>((resolve,reject) => tasks.push({resolve,reject}));
}, {initialValue:"old"});
const {state, refetch, mutate} = selected;

mount(() => <View>
  <Text>{selected()} {state()} {loads()} {aborted()}</Text>
  <Text onPress={() => { route.set(-1); unrelated.set(1); }}>Equivalent</Text>
  <Text onPress={() => route.set(2)}>Replace</Text>
  <Text onPress={() => mutate("local")}>Optimistic</Text>
  <Text onPress={refetch}>Retry</Text>
  <Text onPress={() => {
    tasks[2].resolve("latest");
    tasks[1].resolve("stale");
    tasks[0].reject(Error("late"));
  }}>Finish</Text>
</View>);
