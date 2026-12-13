import { mount, signal, Text, View } from "nsh";

const log = signal("");
const shown = signal(true);
const note = (s: string) => () => log.update(old => old + s);
mount(() => <View>
  <View testID="box" onFocusIn={note("B")} onFocusOut={note("b")}>
    <View testID="one" focusable onFocusIn={note("X")} onFocusOut={note("x")} />
    <If when={shown()}>
      <View testID="two" focusable onFocusIn={note("Y")} onFocusOut={note("y")} />
    </If>
  </View>
  <Text testID="remove" onPress={() => shown.set(false)}>Remove</Text>
  <Text>Focus{log()}.</Text>
</View>);
