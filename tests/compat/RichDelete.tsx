
import { Text, mount } from "nsh";
import { createRichEditor, deleteNode, deleteCurrentNode, deleteRange, cut, setTextSelection,
  undo, setMark, chain, focus, history } from "nsh/base";
function check(ok:boolean, label:string) { if (!ok) throw Error(label); }
const e = createRichEditor({content:"abcdef",plugins:[history({})]});
check(e.run(chain([setTextSelection(2,4),setMark("bold")])), "mark");
const move = cut({from:2,to:4},7);
check(e.can(move) && e.getText() === "abcdef" && e.run(move), "move");
check(e.getText() === "adefbc" && e.selection.head === 4, "mapped target");
check(e.run(setTextSelection(5,7)) && e.isActive("bold"), "moved marks");
check(e.run(undo()) && e.getText() === "abcdef", "undo");
check(e.run(deleteRange({from:2,to:4})) && e.getText() === "adef", "range");
check(!e.run(deleteCurrentNode()), "nonempty");
e.dispose();
const d = createRichEditor({content:"one\n\ntwo",format:"markdown"});
check(d.run(focus("end")) && d.run(deleteNode("paragraph")) && d.getText() === "one" &&
  d.selection.head === 4, "last node");
check(!d.run(deleteNode("blockquote")) && d.run(deleteNode("paragraph")) &&
  d.getText() === "" && d.selection.head === 1, "empty document");
check(d.run(deleteCurrentNode()) && d.selection.head === 1,"delete empty");
d.dispose();
mount(() => <Text>rich deletion passed</Text>);
