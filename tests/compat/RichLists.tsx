
import { Text, mount } from "nsh";
import { createRichEditor, focus, undo, toggleList, clearNodes, toggleWrap, setNode, joinItemBackward,
  joinItemForward, history, updateAttributes, resetAttributes, chain } from "nsh/base";
function check(ok:boolean, label:string) { if (!ok) throw Error(label); }
const bullet = toggleList("bulletList","listItem");
const ordered = toggleList("orderedList","listItem");
const e = createRichEditor({content:"one\n\ntwo",format:"markdown",plugins:[history({})]});
check(e.run(focus("all")) && e.run(bullet) && e.isActive("bulletList") &&
  e.selection.anchor === 3 && e.selection.head === 13, "wrap items");
check(e.run(ordered) && e.isActive("orderedList") && !e.isActive("bulletList"), "convert");
check(e.run(focus("end")) && !e.can(joinItemForward()) && e.run(joinItemBackward()) &&
  e.getText() === "onetwo" && e.selection.head === 9, "backwards");
check(e.run(undo()) && e.run(focus("start")) && !e.can(joinItemBackward()) &&
  e.run(joinItemForward()) && e.selection.head === 3 && e.getText() === "onetwo", "forwards");
check(e.run(clearNodes()) && !e.isActive("orderedList") && e.selection.head === 1, "clear list");
const quote = toggleWrap("blockquote");
check(e.run(quote) && e.isActive("blockquote") && e.run(quote) && !e.isActive("blockquote"), "quote");
check(e.run(bullet) && e.run(setNode("heading",{level:3})) && !e.isActive("bulletList") &&
  e.isActive("heading",{level:3}), "list to heading");
check(e.run(chain([updateAttributes("heading",{level:2}),resetAttributes("heading","level")])) &&
  e.isActive("heading",{level:1}), "heading default");
check(e.run(clearNodes()) && e.isActive("paragraph"), "plain");
check(e.run(bullet) && e.run(bullet) && !e.isActive("bulletList"), "toggle off");
e.dispose();
mount(() => <Text>rich lists passed</Text>);
