import { mount, Text } from "nsh";
import { createRichEditor, RichEditorPlugin, setTextSelection, toggleMark, toggleNode, insertText, undo, redo, history } from "nsh/base";
function check(ok:boolean) { if (!ok) throw Error("rich assertion "+count); ++count; }
let count = 0;
let block = false;
const editor = createRichEditor({content:"# Title\n\nHello world",format:"markdown",plugins:[
  history({depth:3}),new RichEditorPlugin("guard").filterTransaction(tr => !block || !tr.docChanged)
]});
let changes=0;
const stop = editor.on("change",() => ++changes);
check(editor.run(setTextSelection(2)) && editor.isActive("heading",{level:1}));
check(editor.run(setTextSelection(8,13)) && editor.textBetween(8,13) === "Hello");
const before = editor.doc;
check(editor.can(toggleMark("bold")) && !editor.isActive("bold") && editor.doc === before);
check(editor.run(toggleMark("bold")) && editor.isActive("bold") && editor.doc.content?.[0] === before.content?.[0]);
check(editor.run(undo()) && !editor.isActive("bold") && editor.redoDepth === 1);
check(editor.run(redo()) && editor.isActive("bold"));
check(editor.run(toggleNode("heading","paragraph",{level:2})) && editor.isActive("heading",{level:2}));
check(editor.run(toggleNode("heading","paragraph",{level:2})) && editor.isActive("paragraph"));
block=true;
check(!editor.run(insertText("blocked")) && changes === 5);
block=false;
stop();
check(editor.run(insertText("中文🍎")) && editor.selection.head === 12 && changes === 5 && editor.undoDepth === 3);
check(editor.run(setTextSelection(2,12)) && editor.run(insertText("X")) && editor.textBetween(0,50) === "TX world");
editor.dispose();
check(!editor.run(undo()));
mount(() => <Text>rich {count}</Text>);
