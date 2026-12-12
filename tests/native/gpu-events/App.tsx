import { gpuView, host, mount, signal, Text, View } from "nsh";

type Samples = { sampleReady: { value: number; label: string }; done: number };
const Meter = gpuView<{ value: number }, Samples>("probe/meter", {
  props: ["value"], events: ["sampleReady", "done"],
});
const visible = signal(true), value = signal(1), log = signal("");

mount(() => <View>
  <Text>Events {log()}</Text>
  <Text testID="change" onPress={() => value.set(2)}>Change</Text>
  <Text testID="restore" onPress={() => { value.set(3); visible.set(true); }}>Restore</Text>
  <If when={visible()}>
    <Meter value={value()} style={{width: 40, height: 40}}
      onSampleReady={data => {
        if (host.params.fail) throw new Error("meter callback failed");
        log.update(s => s + data.label + data.value);
        // Both events in this batch arrive before the reactive unmount.
        if (data.value === 2) visible.set(false);
      }}
      onDone={n => log.update(s => s + "/" + n)}>
      <Text>Layer</Text>
    </Meter>
  </If>
</View>);
