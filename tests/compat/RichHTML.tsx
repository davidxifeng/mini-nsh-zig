import { mount, Text } from "nsh";
import { createRichEditor, history, defineExtension, RichEditorPlugin, undo } from "nsh/base";
const formula = defineExtension({
  name:"formula",
  node:{group:"inline",inline:true,atom:true,attrs:{raw:{}},renderText:"{raw}",
    toDOM:["span",{"data-source":{attr:"raw"}},{attr:"raw"}],
    parseDOM:[{tag:"span[data-source]",getAttrs:{raw:"data-source"}}]},
});
const source = '<h2>示例</h2><p><strong>😀</strong> <span data-source="a &lt; &quot;x&quot;">a &lt; &quot;x&quot;</span><br>末尾</p>';
const from = createRichEditor({content:source,format:"html",extensions:[formula]});
if (from.getHTML() !== source) throw Error(from.getHTML());
const text = '示例\n😀 a < "x"\n末尾';
if (from.getText() !== text || from.textBetween() !== text) throw Error(from.getText());
let calls = 0;
const plugin = new RichEditorPlugin("clipboard").handlePaste((_slice,clip) => {
  if (clip.text !== text || clip.html !== source) throw Error("clipboard changed");
  ++calls;
  return false;
});
const to = createRichEditor({extensions:[formula],plugins:[plugin,history({})]});
if (!to.pasteHTML(source) || to.getHTML() !== source || calls !== 1) throw Error(to.getHTML());
if (!to.run(undo()) || !to.isEmpty) throw Error("undo");
const clean = createRichEditor({content:'<p>A<script>skip</script><a href="javascript:skip">B</a>&#x1f600;</p>',format:"html"});
if (clean.getHTML() !== "<p>AB😀</p>") throw Error(clean.getHTML());
mount(() => <Text>rich HTML passed</Text>);
