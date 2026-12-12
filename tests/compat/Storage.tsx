import { Storage, mount, signal, Text, View } from "nsh";
const status = signal("checking");
async function run() {
  const saved = await Storage.getItem("theme");
  if (saved !== null) {
    status.set("restored " + saved);
    return;
  }
  const first = Storage.setItem("z", "one");
  const before = Storage.getItem("z");
  const last = Storage.setItem("z", "two");
  await Promise.all([first, last, Storage.setItem("__proto__", "safe"), Storage.setItem("a", "🌸\0z")]);
  if (await before !== "one" || await Storage.getItem("z") !== "two") throw Error("order");
  if (await Storage.getItem("a") !== "🌸\0z" || (await Storage.keys()).join(",") !== "__proto__,a,z") throw Error("keys");
  await Storage.removeItem("a");
  if (await Storage.getItem("a") !== null) throw Error("missing");
  if (!(await Storage.getItem(1 as any).catch(e => e instanceof TypeError))) throw Error("argument");
  await Storage.clear();
  if ((await Storage.keys()).length) throw Error("clear");
  await Storage.setItem("theme", "夜");
  const code = await Storage.setItem("theme", "x".repeat(5 * 1024 * 1024)).catch(e => e.code);
  if (code !== "ERR_NSH_QUOTA_EXCEEDED" || await Storage.getItem("theme") !== "夜") throw Error("quota");
  status.set("saved");
}
mount(() => <View testID="clear" onPress={async () => {
  await Storage.clear();
  status.set("cleared " + (await Storage.keys()).length);
}}><Text>{status()}</Text></View>);
run();
