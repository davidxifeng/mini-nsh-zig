// Embedded with base.js. A List row can supply its existing document slice,
// sharing the parse with navigation, search and statistics.
import { Clipboard, openUrl, colorScheme as textScheme } from "nsh";
import { parseMarkdown, bindText, richText, setText, documentSize, editorUpdate as textUpdate } from "nsh:rt";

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

// One native text node per block. Formatting, links and selection use ranges in
// the same backing string, so wrapping never splits a paragraph into flex items.
function formatText(block, styles, selectable, register) {
  let text = "";
  const runs = [];
  const base = styles.root ?? {};
  function append(value, style, flags, link) {
    if (!value) return;
    text += value;
    if (style.fontWeight === "bold" || +style.fontWeight >= 600) flags |= 1;
    if (style.textDecorationLine === "underline") flags |= 16;
    if (style.textDecorationLine === "line-through") flags |= 4;
    if (style.fontFamily?.includes("Mono")) flags |= 8;
    runs.push(text.length, flags | (selectable ? 32 : 0), link, style.fontSize ?? 0,
      style.lineHeight ?? 0, style.color, style.backgroundColor, style.letterSpacing ?? 0);
  }
  function inline(nodes, style, flags = 0, link = 0) {
    for (const node of nodes ?? []) {
      let bits = flags, token = link, local;
      switch (node.type) {
        case "strong": bits |= 1; break;
        case "emphasis": bits |= 2; break;
        case "strikethrough": bits |= 4; break;
        case "code": case "keyboard": bits |= 8; local = {backgroundColor:"#80808020"}; break;
        case "underline": bits |= 16; break;
        case "link": case "footnoteReference":
          token = register(node.url ?? "#footnote-" + node.label);
          local = {color:"#1466ca", textDecorationLine:"underline", ...styles.link};
          break;
        case "highlight": local = {backgroundColor:node.color ?? "#f9d85d"}; break;
        case "textStyle": local = {color:node.color}; break;
      }
      const override = styles[node.type];
      const next = local || override ? {...style,...local,...override} : style;
      if (node.content) inline(node.content,next,bits,token);
      else append(node.type === "break" ? "\n" : node.type === "footnoteReference"
        ? "[" + node.index + "]" : node.alt ?? node.code ?? node.tex ?? node.text, next, bits, token);
    }
  }
  function draw(b, parent) {
    const kind = b.alert ? "alert" : b.type;
    const style = {...parent, ...styles[kind]};
    if (b.type === "heading") {
      Object.assign(style, {fontSize:[0,28,24,21,18,16,14][b.level],fontWeight:"bold"},
                    styles.heading, styles["heading"+b.level]);
    }
    const newline = () => append("\n",style,0,0);
    switch (b.type) {
      case "list":
        b.items.forEach((item,i) => {
          if (i) newline();
          const marker = item.checked != null ? (item.checked ? "☑ " : "☐ ") :
            b.ordered ? (i+(b.start ?? 1)) + ". " : "• ";
          append(marker,{...style,...styles.listMarker},0,0);
          item.children.forEach((child,j) => { if (j) newline(); draw(child,style); });
        });
        break;
      case "table":
        [b.head,...(b.rows ?? [])].forEach((row,i) => {
          if (i && (i > 1 || b.head.length)) newline();
          row.forEach((cell,j) => {
            if (j) append("\t",style,0,0);
            inline(cell.content,{...style,...(i ? styles.tableCell : styles.tableHeaderCell)},i ? 0 : 1);
          });
        });
        break;
      case "codeBlock": {
        const code = {...style,...styles.codeBlockCode};
        if (b.content && inlineText(b.content) === b.code) inline(b.content,code,8);
        else append(b.code,code,8,0);
        break;
      }
      case "details": inline(b.summary,style,1); if (b.children.length) newline();
      case "blockquote":
        b.children.forEach((child,i) => { if (i) newline(); draw(child,style); });
        break;
      default:
        if (b.content) inline(b.content,style);
        else append(blockText(b),style,0,0);
    }
  }
  draw(block,base);
  return {text,runs};
}

// A standalone paragraph image can use the existing native Image cache. Keep
// inline images and unresolved sources readable via their alt text.
function displayBlocks(doc) {
  const blocks = documentBlocks(doc);
  let result;
  for (let i = 0; i < blocks.length; ++i) {
    const b = blocks[i];
    if (b.type !== "paragraph" || b.content.length !== 1) continue;
    const first = b.content[0];
    const link = first.type === "link" && first.content.length === 1 ? first : null;
    const item = link ? link.content[0] : first;
    if (item.type !== "image") continue;
    const size = documentSize(item.src);
    if (!size) continue;
    if (!result) result = blocks.slice();
    result[i] = {type:"picture", item, size, link};
  }
  return result ?? blocks;
}

function picture(props, current) {
  const node = element("image");
  bindProp(node,"src",() => ({url:current().item.src,size:current().size}));
  bindProp(node,"class",() => props.classes?.image ?? "");
  bindProp(node,"style",() => {
    const {width,height} = current().item;
    return {maxWidth:"100%",width,height,...props.styles?.image};
  });
  bindProp(node,"accessibilityLabel",() => current().item.alt ?? current().item.title ?? "");
  if (current().link || "onImagePress" in props) prop(node,"onPress",() => {
    const {item,link} = current();
    if (link) followTextLink(props,link.url,0);
    else {
      const {type,...image} = item;
      props.onImagePress?.(image);
    }
  });
  return node;
}

function followTextLink(props,url,mods) {
  props.onLinkPress?.({url,modifiers:{control:!!(mods&1),alt:!!(mods&2),shift:!!(mods&4),platform:!!(mods&8),altGraph:false}});
  if (props.links === "open" && /^[a-z][a-z0-9+.-]*:/i.test(url)) openUrl(url);
}

function textBlock(props, current) {
  const type = current().type;
  if (type === "picture") return picture(props,current);
  if (type === "rule") {
    const rule = createView();
    bindProp(rule,"style",() => ({height:1,backgroundColor:props.styles?.rule?.borderTopColor ?? "#80808060",...props.styles?.rule}));
    return rule;
  }
  const node = createText();
  const wrap = type === "codeBlock" || type === "blockquote";
  const outer = wrap ? createView() : node;
  const part = () => current().alert ? "alert" : type;
  bindProp(outer,"class",() => props.classes?.[part()] ?? "");
  bindProp(outer,"style",() => ({
    ...(type === "codeBlock" ? {padding:10,backgroundColor:"#80808014",borderRadius:6} :
        type === "blockquote" ? {paddingLeft:12,backgroundColor:"#8080800c"} : {}),
    ...props.styles?.[part()]
  }));
  if (wrap) insert(outer,node);

  let links, serial = 0, listening = false;
  function press(value) {
    const url = links?.get(Number(value) & 0xfffffff);
    if (!url) return;
    followTextLink(props,url,Number(value) >>> 28);
  }
  effect(() => {
    const b = current();
    let next;
    const formatted = formatText(b, props.styles ?? {}, props.selectable, url => {
      if (!next) next = new Map();
      serial = serial % 0xfffffff + 1;
      next.set(serial,url);
      return serial;
    });
    links = next;
    if (links && !listening) { prop(node,"onInputChange",press); listening = true; }
    const {runs,text} = formatted;
    if (!runs.length || (runs.length === 8 && !runs[1] && !runs[2] && !runs[3] &&
        !runs[4] && runs[5] == null && runs[6] == null && !runs[7])) setText(node,text);
    else richText(node,text,runs,8);
  });
  if (type === "codeBlock") {
    let lastLanguage = "", lastDark = false;
    effect(() => {
      const block = current();
      const language = block.content && inlineText(block.content) === block.code ? "" : block.language ?? "";
      const dark = !!language && textScheme() === "dark";
      if (language !== lastLanguage || dark !== lastDark) {
        lastLanguage = language;
        lastDark = dark;
        textUpdate(node,{codeSyntax:{language,dark}});
      }
    });
  }
  if (type === "codeBlock" && "codeBlockActions" in props) {
    each(outer, () => props.codeBlockActions ?? [], action => action.id, action => {
      const button = createView(), label = createText();
      const done = signal(false);
      let timer, disposed = false;
      cleanup(() => { disposed = true; clearTimeout(timer); });
      bindProp(button, "accessibilityLabel", () => action().label ?? action().id);
      prop(button, "style", {alignSelf:"flex-end", padding:4});
      prop(button, "onPress", () => {
        const {type,...code} = current();
        const id = action().id;
        if (id === "copy") {
          Clipboard.writeText(code.code).then(status => {
            if (disposed || status !== "written") return;
            done.set(true);
            clearTimeout(timer);
            timer = setTimeout(() => done.set(false),1600);
          });
        }
        props.onCodeBlockAction?.({id,code});
      });
      bindText(label, () => done() ? "✓" : action().label ?? action().id);
      insert(button,label);
      return button;
    }, true);
  }
  return outer;
}

function markdownFlags(options = {}) {
  return (options.math !== false ? 1 : 0) | (options.frontmatter ? 2 : 0) |
    (options.alerts !== false ? 4 : 0) | (options.preserveLineBreaks ? 8 : 0) |
    (options.links !== false ? 16 : 0) | (options.images !== false ? 32 : 0);
}

// Repair only the unfinished line, leaving literal spans, indented code,
// escapes and ambiguous delimiter runs to markdown-rs.
function streamingTail(source) {
  const start = source.lastIndexOf("\n") + 1;
  const line = source.slice(start);
  if (!/[*_~]/.test(line) || /[\\\x60<>$]|\x7e{3}|^(\t|    )/m.test(source)) return source;
  const stack = [];
  const markers = /\*+|_+|~~/g;
  let match;
  while ((match = markers.exec(line))) {
    const token = match[0], i = match.index;
    if (token.length > 3) return source;
    const left = i ? line[i-1] : "", right = line[markers.lastIndex] ?? "";
    if (token[0] === "_" && /\w/.test(left) && /\w/.test(right)) continue;
    if (stack.at(-1) === token && left && !/\s/.test(left)) stack.pop();
    else if (right && !/\s/.test(right)) stack.push(token);
    else if (!right && /\s/.test(left)) return source.slice(0,start+i).trimEnd();
  }
  return stack.length ? source.trimEnd() + stack.reverse().join("") : source;
}

function blockReader(props) {
  let previous, flags, offset = 0, prefix = [];
  return () => {
    const doc = props.document;
    const options = props.options;
    if (doc || !options?.streaming) {
      previous = undefined;
      offset = 0;
      prefix = [];
      return displayBlocks(doc ?? TextView.parse(props.markdown ?? "",options));
    }
    const source = props.markdown ?? "", next = markdownFlags(options);
    if (flags !== next || previous === undefined || !source.startsWith(previous)) {
      offset = 0;
      prefix = [];
    }
    // Repair against the original source so a cached boundary cannot change
    // whether markup is treated as a literal. Only the suffix crosses the ABI.
    const prepared = streamingTail(source);
    let tail = parseMarkdown(prepared.slice(offset),next | 64);
    // A later definition can turn a literal in any earlier block into a link.
    // A new heading can share its slug with one in the retained prefix.
    if (offset && tail._global) {
      offset = 0;
      prefix = [];
      tail = parseMarkdown(prepared,next | 64);
    }
    previous = source;
    flags = next;
    const blocks = prefix.length ? prefix.concat(displayBlocks(tail)) : displayBlocks(tail);
    if (tail._keep) {
      offset += tail._offset;
      prefix = blocks.slice(0,prefix.length+tail._keep);
    }
    return blocks;
  };
}

export function TextView(props) {
  const view = root(props, () => [props.class ?? props.className, props.classes?.root].join(" "),
    () => ({gap:8, ...props.styles?.root, ...props.style}));
  each(view, blockReader(props),
    (b,i) => i + ":" + b.type + (b.link ? ":link" : ""), block => textBlock(props,block), true);
  if ("streamingCaret" in props)
    cond(view, () => !!props.options?.streaming, () => props.streamingCaret);
  return view;
}

TextView.parse = (source, options) =>
  parseMarkdown(options?.streaming ? streamingTail(source) : source, markdownFlags(options));

TextView.plainText = doc => {
  let result = "";
  for (const block of documentBlocks(doc)) {
    if (result) result += "\n\n";
    result += blockText(block);
  }
  return result;
};
