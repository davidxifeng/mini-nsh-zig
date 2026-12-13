import { mount, signal, View, Text } from "nsh";
import { OtpInput, type OtpInputRef } from "nsh/base";
const code = signal("");
const blocked = signal(false);
const visible = signal(true);
const ref = signal<OtpInputRef | null>(null);
const edits = signal<string[]>([]);
const done = signal("");
const changes = signal("");
mount(() => <View>
  <Text testID="focus" onPress={() => ref()?.focus()}>Focus</Text>
  <Text testID="echo" onPress={() => code.set(edits()[0])}>Echo</Text>
  <Text testID="set" onPress={() => code.set("Q")}>Set</Text>
  <Text testID="block" onPress={() => blocked.set(true)}>Disable</Text>
  <Text testID="remove" onPress={() => visible.set(false)}>Remove</Text>
  <If when={visible()}>
    <OtpInput length={4} ref={ref} validationType="alphanumeric" accessibilityLabel="Passcode"
      value={code()} onChange={e => edits.update(list => [...list,e.value])}
      onComplete={e => done.set(e.value)} disabled={blocked()}
      onFocus={() => changes.update(s => s+"+")} onBlur={() => changes.update(s => s+"-")}/>
  </If>
  <Text>Reported {edits().join(",")} done {done()}</Text>
  <Text>Focus {changes()}.</Text>
  <Text>Mounted {String(ref()!=null)}</Text>
</View>);
