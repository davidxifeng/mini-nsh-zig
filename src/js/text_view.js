// Embedded with base.js. A List row can supply its existing document slice,
// sharing the parse with navigation, search and statistics.
import { parseMarkdown, bindText } from "nsh:rt";

function inlineText(content) {
  let result = "";
  for (const node of content ?? []) {
    switch (node.type) {
      case "break": result += "\n"; break;
      case "footnoteReference": result += "[" + node.index + "]"; break;
      case "image": result += node.alt ?? ""; break;
      default: result += node.text ?? node.code ?? node.tex ?? inlineText(node.content);
    }
  }
  return result;
}

function blockText(block) {
  switch (block.type) {
    case "list": return block.items.map(item => item.children.map(blockText).join("\n")).join("\n");
    case "table": return [block.head, ...(block.rows ?? [])].filter(row => row.length)
      .map(row => row.map(cell => inlineText(cell.content)).join("\t")).join("\n");
    case "details": return [inlineText(block.summary), ...block.children.map(blockText)].join("\n\n");
    case "codeBlock": return block.code.replace(/\n+$/, "");
    case "math": return block.tex;
    default: return block.text ?? block.children?.map(blockText).join("\n\n") ?? inlineText(block.content);
  }
}

function documentBlocks(doc) {
  return doc.footnotes?.length ? doc.blocks.concat(...doc.footnotes.map(f => f.children)) : doc.blocks;
}

export function TextView(props) {
  const view = root(props, () => [props.class ?? props.className, props.classes?.root].join(" "),
    () => ({gap: 8, ...props.styles?.root, ...props.style}));
  each(view, () => documentBlocks(props.document ?? TextView.parse(props.markdown ?? "", props.options)),
    "index", block => {
      const text = createText();
      bindText(text, () => blockText(block()));
      bindProp(text, "class", () => props.classes?.[block().type] ?? "");
      bindProp(text, "style", () => {
        const b = block(), styles = props.styles;
        return b.type === "heading" ? {fontSize: [0,28,24,21,18,16,14][b.level],fontWeight:"bold",
          ...styles?.heading, ...styles?.["heading"+b.level]} : styles?.[b.type] ?? {};
      });
      return text;
    }, true);
  return view;
}

TextView.parse = (source, options = {}) => parseMarkdown(source,
  (options.math !== false ? 1 : 0) | (options.frontmatter ? 2 : 0) |
  (options.alerts !== false ? 4 : 0) | (options.preserveLineBreaks ? 8 : 0) |
  (options.links !== false ? 16 : 0) | (options.images !== false ? 32 : 0));

TextView.plainText = doc => {
  let result = "";
  for (const block of documentBlocks(doc)) {
    if (result) result += "\n\n";
    result += blockText(block);
  }
  return result;
};
