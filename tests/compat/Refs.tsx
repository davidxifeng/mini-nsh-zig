import { If, Input, Text, View, mount, signal, type InputRef, type RefCallback } from "nsh";

const field = signal<InputRef | null>(null);
const optional = signal<InputRef>();
let plain: InputRef | undefined;
const fields: { first?: InputRef; second?: InputRef } = {};
let key: keyof typeof fields = "first";
const visible = signal(true);
let calls = 0, mounts = 0;
const track: RefCallback = node => { if (!node.id) throw Error("missing id"); calls++; };
const state = signal("Ready");

function verify() {
  const node = field.peek();
  if (visible()) {
    if (calls !== ++mounts || !node || node.id < 1) throw Error("missing host ref");
    if (!plain || !fields[key] || !optional.peek()) throw Error("missing assignment");
    key = "second";
    state.set("Attached");
    visible.set(false);
  } else {
    if (calls !== mounts || node !== null) throw Error("stale ref");
    if (plain || fields.first || fields.second || optional.peek() !== undefined) throw Error("stale assignment");
    state.set("Released");
    visible.set(true);
  }
}

mount(() => (
  <View>
    <If when={visible()}>
      <View ref={track}>
        <Input ref={field} /><Input ref={plain} /><Input ref={optional} /><Input ref={fields[key]} />
      </View>
    </If>
    <View testID="verify" onPress={verify}><Text>{state()}</Text></View>
  </View>
));
