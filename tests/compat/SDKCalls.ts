// Type-only calls checked independently against both generated SDKs.
import { Scrollbar, type DataTableRef, type DiffViewRef, type EditorRef,
  type RichEditorRef, type RichEditorSession } from "nsh/base";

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
