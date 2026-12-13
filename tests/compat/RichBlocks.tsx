import { Text, mount } from "nsh";
import { createRichEditor, setTextSelection, wrapIn, lift, wrapInList, splitListItem, sinkListItem,
         liftListItem, undo, chain, first, selectAll, insertText } from "nsh/base";
const e = createRichEditor({content:"one two"});
const item = "listItem";
if (!e.run(wrapIn("blockquote")) || !e.run(lift()) || !e.run(wrapInList("bulletList")) ||
    !e.isActive("bulletList") || !e.run(setTextSelection(6)) || !e.run(splitListItem(item)))
  throw Error("split " + e.getMarkdown());
const original = e.doc;
if (!e.can(sinkListItem(item)) || e.doc !== original || !e.run(sinkListItem(item)) ||
    e.resolve(e.selection.head).depth !== 5 || !e.run(liftListItem(item)) ||
    e.resolve(e.selection.head).depth !== 3 || !e.run(first([liftListItem(item),selectAll()])) ||
    e.isActive("bulletList")) throw Error("lift " + e.getMarkdown());
const depth = e.undoDepth;
if (!e.run(chain([selectAll(),insertText("x")])) || e.getText() !== "x" ||
    e.undoDepth !== depth+1 || !e.run(undo()) || e.getText() !== "one\n two") throw Error("undo");
mount(() => <Text>blocks passed</Text>);
