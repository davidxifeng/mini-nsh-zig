// Type-only calls checked independently against both generated SDKs.
import type { List, Overlay } from "nsh";
import { type DataTable, type RichEditor, Scrollbar, type DataTableRef, type DiffViewRef, type EditorRef,
  type RichEditorRef, type RichEditorSession, type RichStepJSON, type RichSliceJSON } from "nsh/base";

export function calls(table: DataTableRef, diff: DiffViewRef, code: EditorRef,
                      view: RichEditorRef, session: RichEditorSession,
                      queue: ReadableStreamDefaultController<string>) {
  table.select();
  diff.setSelectedLines();
  Scrollbar.setTheme();
  queue.enqueue();
  const active: boolean = session.isActive();
  session.isActive(null, {level: 2});
  session.isActive("heading", null);
  const cursor = {line: 1, column: 1};
  code.revealPosition(cursor, false);
  view.setSelection(1, 1);
  // @ts-expect-error the reference requires an explicit centering decision
  code.revealPosition(cursor);
  // @ts-expect-error the view needs both ends even for a collapsed selection
  view.setSelection(1);
  // @ts-expect-error a transaction must specify its steps
  session.dispatch({selection: {type:"all"}});
  // @ts-expect-error a wrong stream element type is still invalid
  queue.enqueue(1);
  return active;
}

export function replacement(session: RichEditorSession, slice: RichSliceJSON) {
  const step: RichStepJSON = {stepType:"replaceAround", from:0, to:5,
    gapFrom:0, gapTo:5, insert:1, structure:true, slice};
  session.dispatch({steps:[step]});
  session.applyTransaction({steps:[{stepType:"replace", from:2, to:2,
    slice:{content:[{type:"paragraph"}], openStart:1, openEnd:1}}]});
  session.dispatch({steps:[
    {stepType:"addMark",from:1,to:2,mark:{type:"bold"}},
    {stepType:"attr",pos:0,attr:"level",value:2}
  ]});
  // @ts-expect-error both SDKs require a discriminator
  const missing: RichStepJSON = {from:1, to:1};
}

type EventArg<T> = T extends (event: infer E) => void ? E : never;
type Rich = Parameters<typeof RichEditor>[0];

export function events(
  selection: EventArg<Parameters<typeof List>[0]["onSelectionChange"]>,
  paste: EventArg<Rich["onPasteFiles"]>,
  menu: EventArg<Rich["onTableMenu"]>,
  outside: EventArg<Parameters<typeof Overlay>[0]["onPressOutside"]>,
  double: EventArg<Parameters<typeof DataTable>[0]["onDoublePress"]>,
) {
  const start: string | undefined = selection.anchor?.key;
  const end: number | undefined = selection.focus?.offset;
  const bytes: Uint8Array = paste.paste.files[0].data;
  const size: number = paste.paste.tooLarge[0].size;
  const width: number = menu.bounds.size.width;
  const column: number | null | undefined = menu.column;
  const x: number = outside.pagePosition.x;
  const row: number | null | undefined = double.target.row;
  const noCell: typeof double.target = {row:null,column:null};
  // @ts-expect-error DataTable reports a nested target
  double.row;
  // @ts-expect-error the outside position is relative to the page
  outside.position;
  // @ts-expect-error oversized files have no bytes
  paste.paste.tooLarge[0].data;
  return [start, end, selection.text, selection.dragging, bytes, size, menu.table, width, column, x, row, noCell];
}

// The four style families must work with either generated SDK.
import type { ViewStyle, ImageStyle, InputStyle, TextStyle } from "nsh";
const paint: ViewStyle = { fill: "currentColor", stroke: "none", strokeDasharray: 3, strokeWidth: "2" };
const image: ImageStyle = { ...paint, width: 24, strokeDasharray: "4 2" };
const input: InputStyle = {
  fontStyle: "italic", lineHeight: 18, textAlign: "center", fontFamily: "Menlo",
  textDecorationLine: "underline", numberOfLines: 1, letterSpacing: 1, fill: "#345",
};
const text: TextStyle = input;
const view: ViewStyle = image;
// @ts-expect-error dash lengths are numbers or strings
const badDash: ImageStyle = { strokeDasharray: [4, 2] };
// @ts-expect-error an input cannot use an arbitrary alignment
const badAlign: InputStyle = { textAlign: "sideways" };
