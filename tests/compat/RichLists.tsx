
import { Text, mount } from "nsh";
import { createRichEditor, focus, undo, toggleList, clearNodes, toggleWrap, setNode, joinItemBackward,
  joinItemForward, history, deleteNode, setTextSelection, updateAttributes, resetAttributes, chain } from "nsh/base";
function check(ok:boolean, label:string) { if (!ok) throw Error(label); }
const bullet = toggleList("bulletList","listItem");
const ordered = toggleList("orderedList","listItem");
const e = createRichEditor({content:"one\n\ntwo",format:"markdown",plugins:[history({})]});
check(e.isActive() && e.isActive(null, null) && !e.isActive(null, {level: 2}), "optional active type");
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
// Native Shell toggle_list_converts_every_level_of_a_nested_list.
for (const [anchor,head] of [[8,8],[3,3],[3,15],[8,15]]) {
  const nested = createRichEditor({content:"1. a\n   1. b\n2. c",format:"markdown"});
  check(nested.run(setTextSelection(anchor,head)) && nested.run(bullet), "convert nested");
  const outer = nested.getJSON().content![0];
  check(outer.type === "bulletList" && outer.content![0].content![1].type === "bulletList" &&
    nested.selection.anchor === anchor && nested.selection.head === head, "list depth and range");
  nested.dispose();
}
const last = createRichEditor({content:"- x",format:"markdown"});
check(last.run(deleteNode("listItem")), "delete last item");
const item = last.getJSON().content![0].content![0];
check(item.type === "listItem" && item.content![0].type === "paragraph", "empty list schema");
last.dispose();
mount(() => <Text>rich lists passed</Text>);
