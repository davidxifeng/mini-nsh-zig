import { keymap, signal, effect, cleanup, mount, Text, View } from "nsh";
import { Input } from "nsh/base";
import { keymap as other } from "nsh/keymap";

if (keymap !== other || keymap.label("mod+shift+g") !== "⇧⌘G" ||
    keymap.label("opt+down") !== "⌥↓" || keymap.label("escape") !== "⎋" ||
    keymap.label("mod+\\") !== "⌘\\") throw Error("shortcut labels");

const result = signal("idle");
const find = signal(false);
const count = signal(0);
for (const bad of ["mod+Q", "mod+alt+h", "ctrl+mod+f", "mod+?", "f25", "mod+cmd+n"]) {
  let rejected = false;
  try { keymap.bind({ "mod+b": () => result.set("partial"), [bad]: () => {} }); }
  catch (e) { rejected = e instanceof TypeError; }
  if (!rejected) throw Error("accepted " + bad);
}
const off = keymap.bind("mod+x", () => result.set("removed"));
off();
off();
function Screen() {
  keymap.bind("1", () => count.set(count() + 1));
  keymap.bind("mod+c", () => result.set("copy"));
  keymap.bind("mod+f", () => { result.set("find"); find.set(true); });
  keymap.bind("escape", () => result.set("fallback"));
  keymap.bind("Mod+Shift+D", e => result.set(e.keystroke), {when:"notEditing"});
  keymap.bind("alt+down", () => count.set(count() + 1), {repeat:true, passThrough:true});
  effect(() => {
    if (!find()) return;
    keymap.bind("escape", () => { result.set("closed"); find.set(false); }, {when:"always"});
    const undo = keymap.bind({
      enter: () => result.set("next"),
      "shift+enter": () => result.set("previous"),
      "mod+c": () => result.set("override"),
    }, {when:"always"});
    cleanup(undo);
  });
  return <View><Input testID="q" /><Text>{result()}</Text><Text>{count()}</Text></View>;
}
mount(Screen);
