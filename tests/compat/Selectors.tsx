import { If, Text, View, mount, signal } from "nsh";

const first = signal(true);
const toggle = () => first.set(!first());

mount(() => (
  <View>
    <View testID={first() ? "start" : "reset"} onPress={toggle}>
      <Text>Choose</Text>
    </View>
    <View testID="disabled" disabled onPress={toggle}><Text>Disabled</Text></View>
    <View testID="same" onPress={toggle}><Text>Choose</Text></View>
    <View testID="same" onPress={toggle}><Text>Choose</Text></View>
    <View style={{ display: "none" }}><Text>Hidden label</Text></View>
    <If when={first()} else={<Text>Second</Text>}>
      <View testID="branch" onPress={toggle}><Text>First</Text></View>
    </If>
  </View>
));
