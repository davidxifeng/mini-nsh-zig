import { cleanup, If, List, mount, signal, Text, View } from "nsh";

const version = signal(0);
const visible = signal(true);
const summary = signal("pending");
let reads = 0, evaluations = 0, releases = 0, sources = 0;

function source() {
  sources++;
  const v = version();
  return {
    length: 100000,
    at(index: number) {
      reads++;
      return index === 1 ? "version " + v : "stable " + index;
    }
  };
}
function label(item: () => string) {
  evaluations++;
  return item() + "/" + item();
}
function inspect() {
  summary.set([sources, reads, evaluations, releases].join("/"));
}
mount(() => <View>
  <If when={visible()}>
    <List each={source()} itemHeight={40} overscan={0} style={{height:120}}>
      {item => {
        cleanup(() => { releases++; });
        return <Text>{label(item)}</Text>;
      }}
    </List>
  </If>
  <View testID="check" onPress={inspect}><Text>{summary()}</Text></View>
  <View testID="edit" onPress={() => version.set(version() + 1)} />
  <View testID="toggle-list" onPress={() => visible.set(!visible())} />
</View>);
