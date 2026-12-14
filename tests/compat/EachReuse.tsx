import { mount, signal, cleanup, effect, View, Text } from "nsh";

const rows = signal([0, 1, 2]);
const tick = signal(0);
const report = signal("ready");
let mounts = 0, drops = 0, reads = 0, next = 3;

function replace() {
  for (let i = 0; i < 256; i++) rows.set([0, next++, 2]);
  tick.update(n => n + 1);
  report.set([mounts, drops, reads].join("/"));
}

mount(() => <View>
  <Each of={rows()} key={id => id}>
    {(row, index) => {
      const instance = ++mounts;
      effect(() => { tick(); reads++; });
      cleanup(() => { drops++; });
      return <Text>row {row()} at {index()} instance {instance}</Text>;
    }}
  </Each>
  <View testID="cycle" onPress={replace}><Text>{report()}</Text></View>
</View>);
