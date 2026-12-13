import { gpuView, mount, signal, Text, View } from "nsh";

const Model = gpuView<{ revision: number }>("probe/model", { props: ["revision"] });
const revision = signal(1), width = signal(80), attached = signal(true);

mount(() => <View>
  <Text testID="resize" onPress={() => width.set(120)}>Resize</Text>
  <Text testID="hide" onPress={() => width.set(0)}>Collapse</Text>
  <Text testID="swap" onPress={() => revision.update(n => n + 1)}>Replace</Text>
  <Text testID="toggle" onPress={() => attached.update(v => !v)}>Toggle</Text>
  <If when={attached()}>
    <Model revision={revision()} style={{width:width(), height:60}}/>
  </If>
</View>);
