import { mount, signal, View } from "nsh";
const on = signal(false);
const ids = signal(["a", "b"]);
function Cover() {
  return <If when={on()}><View testID="cover" class="absolute inset-0"/></If>;
}
function Chips() {
  return <Each of={ids()} key={id => id}>
    {id => <View testID={id()} class="size-4"/>}
  </Each>;
}
function flip() {
  ids.set(on() ? ["a", "b"] : ["b", "c", "a"]);
  on.set(!on());
}
mount(() => <View testID="host" class="w-48 h-20 flex-row gap-2" onPress={flip}>
  <View class="size-4"/>
  <Chips/>
  <Cover/>
  <View testID="last" class="size-4"/>
</View>);
