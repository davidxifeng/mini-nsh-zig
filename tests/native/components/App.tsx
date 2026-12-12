import { AnimatedValue, mount, nativeComponent, signal, Text, View } from "nsh";
import type { NativeComponentRef } from "nsh";

const Badge = nativeComponent<
  {title?: string | null; level: number; meta: {active: boolean}},
  {inspect: string}
>("app.badge", {props: ["title", "level", "meta"], events: ["inspect"]});
const Empty = nativeComponent("unknown.view", {props: []});
const Reserved = nativeComponent("nsh/reserved", {props: []});
const title = signal<string | null | undefined>("桜");
const ref = signal<NativeComponentRef | null>(null);
const level = new AnimatedValue(2);
const log = signal("idle"), show = signal(true);

mount(() => <View style={{width:200, height:300}}>
  <If when={show()}>
    <Badge testID="badge" ref={ref} title={title()} meta={{active:true}} level={level}
      style={{width:84}} onInspect={report => log.set(report)} />
  </If>
  <Text>{log()}</Text>
  <Text testID="inspect" onPress={() => ref()?.command("inspect", {key:"試"})}>Read</Text>
  <Text testID="worker" onPress={() => ref()?.command("worker")}>Worker</Text>
  <Text testID="clear" onPress={() => title.set(null)}>Null</Text>
  <Text testID="remove" onPress={() => { title.set(undefined); level.set(9); }}>Remove</Text>
  <Text testID="toggle" onPress={() => show.set(!show())}>Toggle</Text>
  <Text testID="check" onPress={() => log.set(ref() == null ? "released" : "held")}>Check</Text>
  <Empty testID="empty" style={{width:2, height:3}} />
  <Reserved style={{width:2, height:3}} />
</View>);
