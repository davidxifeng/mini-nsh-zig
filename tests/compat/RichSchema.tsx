import { Text, mount } from "nsh";
import { defineSchema, starterSchema, createRichEditor } from "nsh/base";

const schema = starterSchema();
const doc = schema.parseMarkdown("[Guide][doc]\n\n[doc]: /guide");
const editor = createRichEditor({schema, content:"> a😀",format:"markdown"});
const at = editor.resolve(4);
const tiny = defineSchema({nodes:{doc:{content:"paragraph+"}, paragraph:{content:"text*"}, text:{}}});
let errors = 0;
try { tiny.check(doc); } catch { errors++; }
try { tiny.check({type:"doc"}); } catch { errors++; }
try { editor.nodeAt(8); } catch (e) { if (e instanceof RangeError) errors++; }
if (schema.serialize(doc) !== "[Guide](/guide)" || tiny.serialize(tiny.parse("a\nb"),"text") !== "a\nb" ||
    at.parentOffset !== 2 || at.depth !== 2 || at.end !== 5 || editor.nodeAt(1)?.type !== "paragraph" ||
    editor.nodeAt(5) !== null || editor.findParentNode("blockquote",5)?.start !== 1 || errors !== 3)
  throw Error(JSON.stringify({at,doc,errors}));
mount(() => <Text>schema passed</Text>);
