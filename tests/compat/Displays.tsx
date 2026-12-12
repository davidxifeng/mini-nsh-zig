import { effect, mount, signal, Text, View } from "nsh";
import { displays, type Display } from "nsh/desktop";

const changes = signal(0);
effect(() => {
  const screens: Display[] = displays();
  if (screens !== displays()) throw Error("unstable display snapshot");
  for (const d of screens) {
    const v = d.visibleBounds;
    if (!/^[0-9a-f]{16}$/.test(d.id) || typeof d.name !== "string" ||
        !(d.scaleFactor > 0 && v.size.width > 0 && v.size.height > 0) ||
        !Array.isArray(d.cutouts) || (d.refreshRate !== null && !(d.refreshRate > 0))) throw Error("display fields");
    if (d.primary && (d.bounds.origin.x !== 0 || d.bounds.origin.y !== 0)) throw Error("primary coordinates");
  }
  changes.set(changes.peek() + 1);
});
function corner() {
  const v = displays().find(d => d.primary)?.visibleBounds;
  if (!v) return "offline";
  return "corner " + (v.origin.x + v.size.width - 224) + "," + (v.origin.y + v.size.height - 184);
}
mount(() => <View>
  <Text>{corner()}</Text>
  <Text>Changes {changes()}</Text>
  <Text>{displays().length ? "connected" : "empty"}</Text>
</View>);
