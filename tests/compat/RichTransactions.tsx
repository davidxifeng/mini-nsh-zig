import { mount, Text } from "nsh";
import { createRichEditor, insertText, type RichTransactionJSON } from "nsh/base";

function check(ok:boolean, label:string) { if (!ok) throw Error(label); }
function capture() {
  const editor = createRichEditor({content:"a", plugins:[]});
  const pending: RichTransactionJSON[] = [];
  editor.dispatchTransaction = tr => { pending.push(tr); };
  return {editor, pending};
}

const {editor, pending} = capture();
check(editor.run(insertText("x")) && editor.getText() === "a", "deferred");
const first = pending[0];
check(typeof first.id === "number" && typeof first.time === "number" && first.docChanged === true &&
  first.steps[0]?.stepType === "replace" && !("doc" in first), "serialized change");
editor.dispatchTransaction = null;
first.steps.length = 0;
check(editor.applyTransaction(first) === undefined && editor.getText() === "xa", "private original");
check(editor.dispatch({steps:[], selection:{type:"all"}}) === undefined, "void dispatch");

const replay = capture();
replay.editor.run(insertText("x"));
replay.editor.dispatch(replay.pending[0]);
check(replay.pending.length === 2 && replay.pending[1].id !== replay.pending[0].id, "redispatch");
replay.editor.applyTransaction(replay.pending[1]);
replay.editor.applyTransaction(replay.pending[1]);
check(replay.editor.getText() === "xxa", "rebuild consumed transaction from steps");

const stale = capture();
stale.editor.run(insertText("x"));
stale.editor.run(insertText("y"));
stale.editor.applyTransaction(stale.pending[0]);
let rejected = false;
try { stale.editor.applyTransaction(stale.pending[1]); }
catch (err) { rejected = err instanceof Error; }
check(rejected && stale.editor.getText() === "xa", "reject changed document");

const moved = capture();
moved.editor.run(insertText("x"));
moved.editor.applyTransaction({steps:[],selection:{type:"all"}});
moved.editor.applyTransaction(moved.pending[0]);
check(moved.editor.getText() === "xa", "same document after selection change");

const bounded = capture();
for (let i=0; i<33; ++i) bounded.editor.run(insertText("x"));
bounded.editor.applyTransaction({...bounded.pending[0], steps:[], selection:undefined});
check(bounded.editor.getText() === "a", "oldest released");
bounded.editor.applyTransaction({...bounded.pending[1], steps:[]});
check(bounded.editor.getText() === "xa", "next retained");

const fail = capture().editor;
fail.dispatchTransaction = () => { throw Error("drop transaction"); };
check(fail.run(insertText("x")) && fail.getText() === "a", "handler failure");
fail.dispatchTransaction = null;
check(fail.run(insertText("y")) && fail.getText() === "ya", "handler recovery");
mount(() => <Text>transactions passed</Text>);
