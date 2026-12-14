import { cleanup, context, effect, ErrorBoundary, mount, signal, Text, View } from "nsh";

const label = context("outer");
const fail = signal(""), disposed = signal(0), failFallback = signal(false);
let attempts = 0;
function Risky() {
  const n = ++attempts;
  cleanup(() => disposed.update(v => v + 1));
  if (fail() === "body") throw "body";
  effect(() => { if (fail() === "effect") throw 0; });
  function status() {
    if (fail() === "binding") throw new Error("binding");
    return label() + " attempt " + n;
  }
  return <View>
    <Text>{status()}</Text>
    <Text testID="press" onPress={() => { throw new Error("listener"); }}>Crash</Text>
  </View>;
}
function fallback(error: unknown, reset: () => void) {
  if (failFallback()) throw Error("inner fallback");
  return <View>
    <Text>{label()} caught {String(error)}</Text>
    <Text testID="retry" onPress={() => { fail.set(""); reset(); }}>Retry</Text>
    <Text testID="retry-body" onPress={() => { fail.set("body"); reset(); }}>Retry body</Text>
  </View>;
}
function Broken(): never { throw null; }
mount(() => <View>
  <ErrorBoundary fallback={<Text>initial fallback</Text>}><Broken/></ErrorBoundary>
  <ErrorBoundary fallback={(e) => <Text>first binding {String(e)}</Text>}>
    <Text>{() => { throw "failed"; }}</Text>
  </ErrorBoundary>
  <Text>cleaned {disposed()}</Text>
  <Text testID="binding" onPress={() => fail.set("binding")}>Fail binding</Text>
  <Text testID="effect" onPress={() => fail.set("effect")}>Fail effect</Text>
  <Text testID="escalate" onPress={() => failFallback.set(true)}>Escalate</Text>
  <ErrorBoundary fallback={(e) => <Text>outer caught {String(e)}</Text>}>
    <ErrorBoundary fallback={fallback}>
      <label.Provider value="inner"><Risky/></label.Provider>
    </ErrorBoundary>
  </ErrorBoundary>
</View>);
