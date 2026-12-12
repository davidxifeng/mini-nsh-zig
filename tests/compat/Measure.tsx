import { If, Text, View, mount, signal, type ViewRef } from "nsh";

const size = signal(80);
const show = signal(true);
const status = signal("pending");
let saved: ViewRef;
async function read(node: ViewRef) {
  const m = await node.measure();
  if (!m) { status.set("removed"); return; }
  const { origin, size } = m.bounds;
  status.set([origin.x, origin.y, size.width, size.height, m.pagePosition.x, m.pagePosition.y].join("/"));
}
function attach(node: ViewRef | null) {
  if (node) { saved = node; read(node); }
}
function update() {
  if (size() === 80) size.set(100);
  else show.set(false);
  read(saved);
}
mount(() => <View style={{ padding: 10 }}>
  <View style={{ padding: 5 }}>
    <If when={show()}><View ref={attach} style={{ width: size(), height: 20 }} /></If>
  </View>
  <View testID="update" onPress={update}><Text>{status()}</Text></View>
</View>);
