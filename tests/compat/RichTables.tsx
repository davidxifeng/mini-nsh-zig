import { mount, Text } from "nsh";
import { createRichEditor, StarterKit, TableKit, setCellSelection, mergeCells, splitCell,
         addColumnAfter, insertTable, setColumnWidth, undo, redo } from "nsh/base";
const e = createRichEditor({extensions:[StarterKit,TableKit]});
if (e.run(insertTable({cols:-3})) || !e.run(insertTable({rows:2,cols:2}))) throw Error("insert");
if (!e.run(setCellSelection({anchorCell:2, headCell:16})) || e.selection.type !== "cell") throw Error("select");
const before = e.doc;
if (!e.can(mergeCells()) || e.doc !== before || !e.run(mergeCells())) throw Error("dry run");
const cell = () => e.getJSON().content![0].content![0].content![0];
if (cell().attrs?.rowspan !== 2 || cell().attrs?.colspan !== 2 || !e.run(undo()) || !e.run(redo())) throw Error("span");
if (!e.run(setColumnWidth({col:1,width:80})) || JSON.stringify(cell().attrs?.colwidth) !== "[0,80]") throw Error("sizes");
if (!e.run(splitCell()) || !e.run(addColumnAfter()) ||
   e.doc.content?.[0].content?.some(row=>row.content?.length !== 3)) throw Error("split");
mount(() => <Text>grid passed</Text>);
