import { mount, signal, cleanup, View, Text } from "nsh";

const label = signal<string | null>("A");
const change = label.set;
const update = label.update;
const removed = signal(0);
let created = 0;
if (label.set !== change || label.update !== update) throw Error("unstable setter");

mount(() => <View>
  <If when={label()} else={<Text>Empty</Text>}>
    {value => {
      const id = ++created;
      cleanup(() => removed.update(n => n + 1));
      return <Text>Instance {id} {value()}</Text>;
    }}
  </If>
  <View testID="replace" onPress={() => change("B")}><Text>Removed {removed()}</Text></View>
  <View testID="clear" onPress={() => update(() => null)}><Text>Clear</Text></View>
</View>);
