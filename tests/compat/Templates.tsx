import { If, Text, View, mount, signal } from "nsh";

const shown = signal(true);
const changes = signal(0);

function Card() {
  return (
    <View class="p-2" style={{ gap: 2 }}>
      <Text style={{ fontSize: 14, color: "#222" }}>Static &amp; shared</Text>
      <View><Text>Nested</Text></View>
    </View>
  );
}

mount(() => (
  <View>
    <View testID="toggle" onPress={() => shown.set(!shown())}>
      <Text>Toggle</Text>
    </View>
    <If when={shown()}>
      <View>
        <Card />
        <Card />
        <View onPress={() => changes.update(n => n + 1)}>
          <View testID="inside"><Text>Press inside</Text></View>
        </View>
      </View>
    </If>
    <Text>Changes {changes()}</Text>
  </View>
));
