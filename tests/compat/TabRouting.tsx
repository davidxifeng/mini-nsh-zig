import { View, Text, keymap, mount, signal } from "nsh";

mount(() => {
  const log = signal("");
  const record = (event: string) => log.set(log() + event);
  const stop = keymap.bind("tab", () => { record("!"); stop(); });
  keymap.bind("shift+tab", () => record("<"), { passThrough: true });
  return <View>
    <Text>{`Tab:` + log()}</Text>
    <View onFocus={() => record("a")} onBlur={() => record("-")} onPress={() => record("A")} style={{height: 30}} />
    <View focusable={false} onFocus={() => record("?")} onPress={() => {}} style={{height: 30}} />
    <View onFocus={() => record("b")} onPress={() => record("B")} style={{height: 30}} />
  </View>;
});
