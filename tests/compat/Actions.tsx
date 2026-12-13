import { mount, signal, effect, Text, View } from "nsh";
import { keymap, type ActionEvent, type KeymapSection } from "nsh/keymap";

const status = signal("idle");
const active = signal(true);
const count = signal(0);
const keys = (name: string) => keymap.keystrokesFor(name).join(" ");
const table: KeymapSection[] = [
  {bindings:{"mod+k":["app::Search",{page:7}],"ctrl+return":"app::Search"}},
  {context:"Editor && !(read-only || language != zig)",bindings:{"mod+k":"editor::Find"}},
];
function App() {
  if (keys("command::Toggle") !== "shift+cmd+p") throw Error("mac default");
  const direct = keymap.bind("mod+k", () => status.set("direct"));
  keymap.load(table);
  keymap.bind("ctrl+enter", null);
  keymap.bind("mod+1", "app::Search");
  keymap.bind("mod+k", null, {context:"Menu"});
  if (keys("app::Search") !== "cmd+k cmd+1" || keys("editor::Find")) throw Error("action resolution");
  for (const bad of ["bad", "app::lower", "app::Bad::Name"]) {
    let ok = false;
    try { keymap.load([{bindings:{"mod+k":null,"mod+j":bad}}]); } catch { ok = true; }
    if (!ok || keys("app::Search") !== "cmd+k cmd+1") throw Error("partial keymap load");
  }
  let invalid = false;
  try { keymap.bind("mod+k",null,{context:"Editor && (active || )"}); } catch { invalid = true; }
  if (!invalid) throw Error("invalid predicate");
  keymap.onAction("app::Search", (e: ActionEvent) => {
    status.set([e.action,e.keystroke,e.args?.page ?? "none"].join(" "));
    if (e.args) e.args.page++;
    count.set(count()+1);
  });
  effect(() => {
    if (active()) keymap.onAction("app::Search", () => status.set("newest"));
  });
  keymap.onAction("command::Toggle", e => status.set(e.keystroke));
  return <View>
    <Text>{status()}</Text><Text>{"Count " + count()}</Text>
    <Text testID="drop" onPress={direct}>Drop</Text>
    <Text testID="remove" onPress={() => active.set(false)}>Remove</Text>
    <Text testID="change" onPress={() => keymap.load('[{"bindings":{"cmd+k":null,"f3":"app::Search"}}]')}>Change</Text>
  </View>;
}
mount(App);
