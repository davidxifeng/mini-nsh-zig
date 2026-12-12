import { View, mount, signal } from "nsh";
import { TextView, type TextViewDocument } from "nsh/base";

function eq(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected))
    throw Error(JSON.stringify({actual, expected}));
}
const parse = TextView.parse;
const doc: TextViewDocument = parse("# Hé**llo**, 中文!\r\n## Héllo 中文\n## Héllo 中文 1\n\n> [!TIP]\n> Next\n\n- [x] one\n- [ ] two");
const [one, two, three, quote, list] = doc.blocks;
eq([one, two, three].map(b => b.type === "heading" && b.anchor), ["héllo-中文","héllo-中文-1","héllo-中文-1-1"]);
eq(quote.type === "blockquote" && quote.alert, "tip");
eq(list.type === "list" && list.items.map(i => i.checked), [true, false]);
eq(TextView.plainText({blocks:[quote, list]}), "Next\n\none\ntwo");
const table = parse("|a|b|\n|:---|---:|\n|~~x~~|y|").blocks[0];
eq(table.type === "table" && table.align, ["left","right"]);
eq(TextView.plainText({blocks:[table]}), "a\tb\nx\ty");
const refs = parse("[a][id] ![b][id] [^y] [^x] [^y]\n\n[id]: https://example.com \"test\"\n[^x]: First\n[^y]: Second");
const p = refs.blocks[0];
eq(p.type === "paragraph" && p.content[0].type === "link" && p.content[0].title, "test");
eq(refs.footnotes?.map(f => f.label), ["y","x"]);
eq(TextView.plainText(refs), "a b [1] [2] [1]\n\nSecond\n\nFirst");
eq(TextView.plainText(parse("a\nb  \nc")), "a b\nc");
eq(TextView.plainText(parse("a\nb", {preserveLineBreaks:true})), "a\nb");
eq(TextView.plainText(parse("![x](a) [link](b) $x$", {math:false,links:false,images:false})), "x link $x$");
eq(parse("---\nname: hi\n---\n\n$x$", {frontmatter:true}).blocks.map(b=>b.type), ["custom","paragraph"]);
let rejected = false;
try { parse("> ".repeat(180) + "nested"); } catch { rejected = true; }
eq(rejected,true);
const update = signal(false);
mount(() => <View testID="next" onPress={() => update.set(true)}>
  <TextView markdown={update() ? "# Updated" : "Hello **Zig**\n\nSecond block"} />
  <TextView document={{blocks:[quote]}} />
</View>);
