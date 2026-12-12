import { If, Input, Text, View, mount, signal, type InputRef, type RefCallback } from "nsh";

const field = signal<InputRef | null>(null);
const visible = signal(true);
let attached = false;
const track: RefCallback = node => { attached = node !== null; };
const state = signal("Ready");

function verify() {
  const node = field.peek();
  if (visible()) {
    if (!attached || !node || node.id < 1) throw Error("missing host ref");
    state.set("Attached");
    visible.set(false);
  } else {
    if (attached || node !== null) throw Error("stale ref");
    state.set("Released");
  }
}

mount(() => (
  <View>
    <If when={visible()}>
      <View ref={track}><Input ref={field} /></View>
    </If>
    <View testID="verify" onPress={verify}><Text>{state()}</Text></View>
  </View>
));
