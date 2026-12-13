import { Keyboard, Text, View, mount, signal, type InputRef } from "nsh";
import { Input } from "nsh/base";

const a = signal<InputRef | null>(null);
const b = signal<InputRef | null>(null);
const log = signal("");
const note = (s: string) => log.update(value => value+s);
mount(() => <View>
  <Input ref={a} onFocus={() => note("A")} onBlur={() => note("a")} />
  <Input ref={b} multiline onFocus={() => note("B")} onBlur={() => note("b")} />
  <Text testID="first" onPress={() => a()?.focus()}>First</Text>
  <Text testID="second" onPress={() => {b()?.focus();a()?.blur()}}>Second</Text>
  <Text testID="blur" onPress={() => a()?.blur()}>Release</Text>
  <Text testID="dismiss" onPress={() => Keyboard.dismiss()}>Dismiss</Text>
  <Text>Changes {log()}.</Text>
</View>);
