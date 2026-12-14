
import { mount, signal, View, Text } from "nsh";

const Show = If;
const Rows = Each;
const enabled = signal(true);
const items = signal(["A","B"]);
let mounts = 0;
mount(() => <View>
  <Text onPress={() => enabled.set(!enabled())}>toggle</Text>
  <Text onPress={() => items.set(["B","A"])}>swap</Text>
  <Show when={enabled()} else={<Text>off</Text>}><Text>on</Text></Show>
  <Rows of={items()} key={(value:string) => value}>{(item:()=>string,index:()=>number) => {
    const id = ++mounts;
    return <Text>{item() + index() + "#" + id}</Text>;
  }}</Rows>
</View>);
