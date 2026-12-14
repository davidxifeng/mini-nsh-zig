
import { Text, mount } from "nsh";
import {createRichEditor, setTextSelection, setMark, focus, extendMarkRange, updateAttributes, resetAttributes,
  scrollIntoView, setMeta, unsetAllMarks, chain, undo, link, history} from "nsh/base";

const editor = createRichEditor({content:"abcdef",plugins:[link({}),history({})]});
function ensure(ok:boolean, label:string) { if (!ok) throw Error(label); }
const url = "https://example.org/";
ensure(editor.run(focus("all")) && editor.selection.anchor === 1 && editor.selection.head === 7,"focus all");
ensure(editor.run(chain([setTextSelection(2,5),setMark("link",{href:url,title:"abc"}),setMark("bold")])),"marks");
ensure(editor.run(focus(3)) && editor.selection.head === 3, "cursor");
ensure(editor.run(extendMarkRange("link",{href:url})) && editor.selection.anchor === 2 && editor.selection.head === 5,"link range");
const previous = editor.getJSON();
ensure(editor.can(updateAttributes("link",{title:"new"})) && JSON.stringify(editor.getJSON()) === JSON.stringify(previous),"dry run");
ensure(editor.run(updateAttributes("link",{title:"new"})) && editor.getAttributes("link").title === "new","merge");
ensure(editor.run(resetAttributes("link",["title"])) && !editor.getAttributes("link").title &&
  editor.getAttributes("link").href === url,"reset");
ensure(editor.run(unsetAllMarks()) && !editor.isActive("link") && !editor.isActive("bold"),"clear");
ensure(editor.run(undo()) && editor.isActive("bold"), "undo restores marks");
const depth = editor.undoDepth;
ensure(editor.run(chain([setMeta("tag","probe"),focus("end"),scrollIntoView()])) &&
  editor.selection.head === 7 && editor.undoDepth === depth, "metadata and scroll");
ensure(!editor.can(updateAttributes("heading",{level:3})), "missing heading");
editor.dispose();
mount(() => <Text>rich marks passed</Text>);
