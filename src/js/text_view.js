// Embedded with base.js. A List row can supply its existing document slice,
// sharing the parse with navigation, search and statistics.
import { Clipboard, openUrl, colorScheme as textScheme } from "nsh";
import { inlineSpan, publishMenu, parseMarkdown, bindText, richText, setText, documentSize, editorUpdate as textUpdate } from "nsh:rt";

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
    case "picture": return block.item.alt ?? "";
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

function markerText(list,item,index) {
  if (item.checked != null) return item.checked ? "☑ " : "☐ ";
  return list.ordered ? (index+(list.start ?? 1)) + ". " : "• ";
}

// One native text node per block. Formatting, links and selection use ranges in
// the same backing string, so wrapping never splits a paragraph into flex items.
function formatText(block, styles, selectable, register, hold) {
  let text = "";
  const runs = [];
  const base = styles.root ?? {};
  function append(value, style, flags, link) {
    if (!value) return;
    text += value;
    if (style.fontWeight != null) {
      flags &= ~(512|1);
      if (style.fontWeight === "bold" || +style.fontWeight >= 700) flags |= 1;
      else if (+style.fontWeight >= 600) flags |= 512;
    }
    if (style.textDecorationLine === "underline") flags |= 16;
    if (style.textDecorationLine === "line-through") flags |= 4;
    if (style.fontFamily?.includes("Mono")) flags |= 8;
    runs.push(text.length, flags | (selectable ? 32 : 0), link, style.fontSize ?? 0,
      style.lineHeight ?? 0, style.color, style.backgroundColor, style.letterSpacing ?? 0);
  }
  function inline(nodes, style, flags = 0, link = 0) {
    for (const node of nodes ?? []) {
      let bits = flags, token = link, local;
      const hit = node[textMatch];
      if (hit) {
        hold(hit);
        const color = textScheme() === "dark" ? "#d97706" : "#fbbf24";
        local = {backgroundColor:color+(hit.active?"8c":"40"),
          ...styles[hit.active?"currentSearchMatch":"searchMatch"]};
      }
      switch (node.type) {
        case "strong": local = {fontWeight:600}; break;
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
    const style = {...parent,
      ...(kind === "tableHeaderCell" ? styles.tableCell : kind === "math" ? styles.math : null),
      ...styles[kind === "math" ? "mathBlock" : kind]};
    if (kind === "tableHeaderCell" && style.fontWeight == null) style.fontWeight = "bold";
    if (b.type === "heading") {
      const size=[0,27,20,17,15,15,15][b.level]??15;
      Object.assign(style, {fontSize:size,fontWeight:600,lineHeight:size*(b.level===1?1.25:1.35),
                            letterSpacing:size*(b.level===1?-0.02:-0.012)},
                    styles.heading, styles["heading"+b.level]);
    }
    const newline = () => append("\n",style,0,0);
    switch (b.type) {
      case "list":
        b.items.forEach((item,i) => {
          if (i) newline();
          const marker = markerText(b,item,i);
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
function displayBlocks(doc,props) {
  const blocks = documentBlocks(doc);
  let result;
  for (let i = 0; i < blocks.length; ++i) {
    const b = blocks[i];
    if (b.type !== "paragraph" || b.content.length !== 1) continue;
    const first = b.content[0];
    const link = first.type === "link" && first.content.length === 1 ? first : null;
    const item = link ? link.content[0] : first;
    if (item.type !== "image") continue;
    const size = props.renderImage ? undefined : documentSize(item.src);
    if (!size && !props.renderImage) continue;
    if (!result) result = blocks.slice();
    result[i] = {type:"picture", item, size, link};
  }
  return result ?? blocks;
}

function picture(props, current, inline=false) {
  const node = props.renderImage ? createView() : element("image");
  if (props.renderImage) {
    if (!inline) prop(node,"style",{width:"100%"});
    each(node,()=>[current()],value=>value,({item,link})=>{
      const {type,...image}=item;
      const holder=createView();
      content(holder,props.renderImage(image,link ? {link:{url:link.url,title:link.title}} : {}));
      return holder;
    });
  } else {
    bindProp(node,"src",() => ({url:current().item.src,size:current().size}));
    bindProp(node,"class",() => props.classes?.image ?? "");
    bindProp(node,"style",() => {
      const {width,height} = current().item;
      return {maxWidth:"100%",width,height,...props.styles?.image};
    });
  }
  prop(node,"role",current().link ? "link" : "button");
  bindProp(node,"accessibilityLabel",() => current().item.alt ?? current().item.title ?? "");
  if (current().link || "onImagePress" in props) prop(node,"onPress",event => {
    const {item,link} = current();
    if (link) followTextLink(props,link.url,event?.modifiers??0);
    else {
      const {type,...image} = item;
      props.onImagePress?.({image});
    }
  });
  return node;
}

function followTextLink(props,url,mods) {
  props.onLinkPress?.({url,modifiers:typeof mods==="object" ? mods : {control:!!(mods&1),alt:!!(mods&2),shift:!!(mods&4),platform:!!(mods&8),altGraph:false}});
  if (props.links === "open" && /^[a-z][a-z0-9+.-]*:/i.test(url)) openUrl(url);
}

const linkMenu=[{id:"openLink"},{id:"copyLink"}];
function textMenu(props,node,lookup,isLive) {
  if (!isLive) {
    let alive=true;
    cleanup(()=>alive=false);
    isLive=()=>alive;
  }
  prop(node,"onContextMenu",event=>{
    const url=lookup?.(event.__textLink);
    const items=(props.contextMenu??linkMenu).filter(item=>url!=null || (item.id!=="openLink" && item.id!=="copyLink"));
    if (!items.length) return props.onContextMenu?.(event);
    if (items.length>65536) throw RangeError("too many context menu entries");
    const rows=items.map(({id,label},i)=>({
      tag:i+1,label:label??(id==="openLink"?"Open Link":id==="copyLink"?"Copy Link":id==="copy"?"Copy":id)
    }));
    publishMenu(JSON.stringify({rows,point:event.pagePosition}),tag=>{
      if (!isLive() || !tag || tag>items.length) return;
      if (url!=null && lookup(event.__textLink)!==url) return;
      const id=items[tag-1].id;
      if (id==="copy") publishMenu("copy",null,2);
      if (id==="openLink") followTextLink(props,url,0);
      if (id==="copyLink") Clipboard.writeText(url);
      props.onContextMenuSelect?.(url==null ? {id} : {id,url});
    },1);
  });
}

function textBlockKey(b,i) {
  return i + ":" + b.type + (b.link ? ":link" : "") + (b.wrap ? ":wrap" : "");
}

// List markers and their bodies have separate selection and layout boxes.
function textPart(node,props,base,override,defaults) {
  bindProp(node,"class",() => {
    const classes = props.classes;
    return override ? [classes?.[base],classes?.[override]].join(" ") : classes?.[base] ?? "";
  });
  bindProp(node,"style",() => {
    const styles = props.styles;
    return {...(base==="tableCell" || base==="mathBlock" ? textSelectionStyle(props) : null), ...defaults?.(), ...styles?.[base], ...(override && styles?.[override])};
  });
  return node;
}

// Number the document, not the order in which a reactive row is mounted.
// Preserve identity for unaffected branches and never annotate the caller's AST.
const taskIndex=Symbol();
function numberTasks(blocks) {
  let next=0;
  function map(items,visit) {
    let copy;
    for (let i=0;i<items.length;i++) {
      const after=visit(items[i]);
      if (after!==items[i]) (copy??=items.slice())[i]=after;
    }
    return copy??items;
  }
  function descend(b) {
    if (b.type==="list") {
      const items=map(b.items,item=>{
        const index=item.checked==null ? null : next++;
        const children=map(item.children,descend);
        return index==null && children===item.children ? item : {...item,[taskIndex]:index,children};
      });
      if (items!==b.items) return {...b,items};
    } else if (b.children) {
      const children=map(b.children,descend);
      if (children!==b.children) return {...b,children};
    }
    return b;
  }
  return map(blocks,descend);
}

function taskMarker(props,item) {
  const node=createView();
  prop(node,"role","checkbox");
  bindProp(node,"accessibilityState",()=>({checked:item().checked}));
  bindProp(node,"accessibilityLabel",()=>{
    const first=item().children[0];
    return first?.type==="paragraph" ? inlineText(first.content) : "";
  });
  prop(node,"onPress",()=>{
    const row=item();
    props.onTaskPress?.({index:row[taskIndex],checked:!row.checked});
  });
  bindProp(node,"class",()=>[
    item().checked?"bg-primary border-primary":"border-muted-foreground",
    props.classes?.listMarker,props.classes?.taskMarker,item().checked?props.classes?.taskMarkerChecked:""
  ].join(" "));
  bindProp(node,"style",()=>({
    width:15,height:15,flexShrink:0,borderWidth:1.5,borderRadius:4,marginTop:5.25,
    alignItems:"center",justifyContent:"center",...props.styles?.listMarker,
    ...props.styles?.taskMarker,...(item().checked && props.styles?.taskMarkerChecked)
  }));
  cond(node,()=>!!item().checked,()=>{
    const mark=createText();
    prop(mark,"class","text-primary-foreground");
    prop(mark,"style",{fontSize:11,lineHeight:13,fontWeight:700});
    setText(mark,"✓");
    return mark;
  });
  return node;
}

function textList(props,current) {
  const list = textPart(createView(),props,"list");
  each(list,() => current().items,(item,i)=>item.checked==null ? i : ~i,(item,index) => {
    const row = textPart(createView(),props,"listItem",null,() => ({flexDirection:"row"}));
    const marker = item().checked!=null ? taskMarker(props,item) :
      textBlock(props,() => ({type:"listMarker",text:markerText(current(),item(),index())}));
    const body = textPart(createView(),props,"listItemContent",null,() => ({flex:1,minWidth:0}));
    insert(row,marker);
    insert(row,body);
    each(body,() => item().children,textKeys(props),child => textBlock(props,child),true);
    return row;
  },true);
  return list;
}

function textPort(parent,props,name,child) {
  const port=textPart(element("scroll"),props,name+"Scroll");
  prop(port,"horizontal",true);
  bindProp(port,"scrollbar",()=>props[name+"Scrollbar"]!==false);
  insert(port,child);
  insert(parent,port);
}

function textRenderer(parent,read,render) {
  each(parent,()=>[read()],value=>value,value=>{
    const {type,...data}=value;
    const slot=createView();
    content(slot,render(data));
    return slot;
  });
}

// One linear pass over a new table. Share column floors across rows,
// including cells spanning several tracks, without measuring native views.
function tableFloors(table) {
  const widths=[];
  const wide=/[\u1100-\u115f\u2e80-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe30-\ufe4f\uff00-\uff60\uffe0-\uffe6\u{1f300}-\u{1faff}\u{20000}-\u{3fffd}]/u;
  for (const row of [table.head,...(table.rows??[])]) {
    let col=0;
    for (const cell of row) {
      let width=0,longest=0;
      for (const c of inlineText(cell.content)) {
        if (c==="\n") width=0;
        else width+=c===" "?0.3:wide.test(c)?1:0.6;
        longest=Math.max(width,longest);
      }
      const span=Math.min(64,Math.max(1,cell.colspan??1));
      const floor=Math.min(longest+2,Math.max(10,Math.min(30,longest/2)))*14/span;
      for (let j=0;j<span;j++,col++) widths[col]=Math.max(widths[col]??0,floor);
    }
  }
  return widths;
}

function textTable(props,current) {
  const table=textPart(createView(),props,"table");
  if (props.renderTableActions) textRenderer(table,current,props.renderTableActions);
  const floors=computed(()=>tableFloors(current()));
  const grid=textPart(createView(),props,"tableGrid",null,()=>({
    flexGrow:1,flexShrink:0,minWidth:Math.ceil(floors().reduce((sum,n)=>sum+n,0))
  }));
  textPort(table,props,"table",grid);
  const row = (cells,head) => {
    const view = textPart(createView(),props,"tableRow",head ? "tableHead" : null,() => ({flexDirection:"row"}));
    const starts=computed(()=>{
      let column=0;
      return cells().map(c=>{const at=column; column+=Math.min(64,Math.max(1,c.colspan??1)); return at});
    });
    each(view,cells,"index",(cell,index) => {
      const type = head ? "tableHeaderCell" : "tableCell";
      return textBlock(props,() => ({type,content:cell().content}),() => {
        const col=starts()[index()], align=current().align?.[col];
        const span=Math.min(64,Math.max(1,cell().colspan??1));
        let width=0;
        for (let i=0;i<span;i++) width+=floors()[col+i]??0;
        return {flexGrow:span,flexBasis:0,minWidth:width,
          textAlign:align && align !== "none" ? align : "left"};
      });
    },true);
    return view;
  };
  each(grid,() => current().head.length ? [current().head] : [],"index",cells => row(cells,true),true);
  each(grid,() => current().rows ?? [],"index",cells => row(cells,false),true);
  return table;
}

function textSelectionStyle(props) {
  return props.selectable ? {userSelect:"text"} : null;
}

function textKeys(props) {
  if (!props.renderMath && !props.renderImage && !props.renderCustom) return textBlockKey;
  return (b,i)=>textBlockKey(b,i)+(needsFlow(props,b) ? ":flow":"");
}

function needsFlow(props,b) {
  return (b.type==="paragraph" || b.type==="heading") && (props.renderMath || props.renderImage || props.renderCustom)
    && b.content.some(n=>renderedInline(props,n));
}

function renderedInline(props,item) {
  if (item.type==="custom" && props.renderCustom) return true;
  if (item.type==="math") return !!props.renderMath;
  if (item.type==="image") return !!props.renderImage;
  return item.content?.some(child=>renderedInline(props,child));
}

// Only a paragraph with a renderer for a non-text object needs layout boxes.
// Group adjacent ordinary runs, preserving their shared native text and links.
function textFlow(props,current) {
  const host=createView();
  each(host,()=>[current()],b=>b,b=>{
    const row=createView();
    prop(row,"style",{flexDirection:"row",alignItems:"center",flexWrap:"wrap"});
    let parts=[], groups=[];
    function finishPart() {
      if (!parts.length) return;
      groups.push({node:element("span"),block:{...b,content:parts}});
      parts=[];
    }
    function flush() {
      if (!groups.length && !parts.length) return;
      if (!groups.length) {
        const chunk={...b,content:parts};
        insert(row,textBlock(props,()=>chunk,undefined,true));
        parts=[];
        return;
      }
      finishPart();
      insert(row,textBlock(props,()=>b,undefined,groups));
      groups=[];
    }
    function visit(item,wrap,link) {
      if (!renderedInline(props,item)) return parts.push(wrap(item));
      if (item.type==="custom" && props.renderCustom) {
        const {type,...data}=item;
        const child=props.renderCustom(data);
        if (inlineSpan(child)) {
          finishPart();
          groups.push({node:child});
        } else {
          flush();
          content(row,child);
        }
        return;
      }
      if (item.content) {
        for(const child of item.content)
          visit(child,n=>wrap({...item,content:[n]}),item.type==="link"?item:link);
        return;
      }
      flush();
      if(item.type==="math") content(row,props.renderMath({tex:item.tex,display:false}));
      else insert(row,picture(props,()=>({item,link}),true));
    }
    for(const item of b.content)visit(item,n=>n);
    flush();
    return row;
  });
  return host;
}

function writeFormatted(node,{runs,text}) {
  if (!runs.length || (runs.length === 8 && !runs[1] && !runs[2] && !runs[3] &&
      !runs[4] && runs[5] == null && runs[6] == null && !runs[7])) setText(node,text);
  else richText(node,text,runs,8);
}

function textBlock(props, current, defaults, plain=false) {
  const type = current().type;
  if (!plain && needsFlow(props,current()))
    return textFlow(props,current);
  if (type === "picture") return picture(props,current);
  if (type === "list") return textList(props,current);
  if (type === "table") return textTable(props,current);
  const render=type==="codeBlock" ? props.renderCodeBlock : type==="custom" ? props.renderCustom :
    type==="math" && props.renderMath ? math=>props.renderMath({...math,display:true}) : null;
  if (render) {
    const custom=createView();
    textRenderer(custom,current,render);
    return custom;
  }
  if (type === "rule") {
    const rule = createView();
    bindProp(rule,"style",() => ({height:1,backgroundColor:props.styles?.rule?.borderTopColor ?? "#80808060",...props.styles?.rule}));
    return rule;
  }
  const node = createText();
  if (type==="heading") {
    prop(node,"role","header");
    bindProp(node,"accessibilityLevel",()=>current().level);
  }
  const wrap = type === "codeBlock" || type === "blockquote";
  const outer = wrap ? createView() : node;
  const part = () => current().alert ? "alert" : type;
  if (type === "tableHeaderCell" || type === "tableCell")
    textPart(node,props,"tableCell",type === "tableHeaderCell" ? type : null,defaults);
  else if (type === "math")
    textPart(node,props,"mathBlock",null,() => ({textAlign:"center"}));
  else {
    bindProp(outer,"class",() => {
      const classes=props.classes;
      const inherited=classes?.root?.split(/\s+/).filter(t=>/^(text-|font-|leading-|tracking-)/.test(t)).join(" ");
      return [type==="codeBlock"?"group":"",inherited,classes?.[part()],type==="heading"?classes?.["heading"+current().level]:""].join(" ");
    });
    bindProp(outer,"style",() => ({
      ...(!wrap && textSelectionStyle(props)),
      ...(current().align && {textAlign:current().align}),
      ...(type === "codeBlock" ? {backgroundColor:"#80808014",borderRadius:8} :
          type === "blockquote" ? {paddingLeft:12,backgroundColor:"#8080800c"} : {}),
      ...props.styles?.[part()],
      ...(type==="heading" && props.styles?.["heading"+current().level])
    }));
  }
  if (type==="codeBlock") {
    textPart(node,props,"codeBlockCode",null,()=>({
      ...textSelectionStyle(props),paddingHorizontal:16,paddingVertical:14,
      ...(current().wrap ? {width:"100%",minWidth:0} : {flexShrink:0})
    }));
    if (current().wrap) insert(outer,node);
    else textPort(outer,props,"codeBlock",node);
  } else if (wrap) {
    if ("selectable" in props) bindProp(node,"style",()=>textSelectionStyle(props)??{});
    insert(outer,node);
  }

  // Moving the current hit invalidates only the native texts containing
  // its old or new range, without rebuilding the document or the other rows.
  let holder;
  if ("searchMatches" in props) {
    const revision = signal(0);
    holder = {hits:new Set(),revision};
    if (props.ref) prop(node,"ref",ref => holder.ref=ref);
    cleanup(detach);
  }
  function detach() {
    for (const hit of holder.hits) hit.holders.delete(holder);
    holder.hits.clear();
  }
  function hold(hit) {
    holder.hits.add(hit);
    hit.holders.add(holder);
  }
  const groups=Array.isArray(plain) ? plain : null;
  if (groups) for(const entry of groups) insert(node,entry.node);
  let links, serial = 0, listening = false;
  function press(value) {
    const url = links?.get(Number(value) & 0xfffffff);
    if (!url) return;
    followTextLink(props,url,Number(value) >>> 28);
  }
  effect(() => {
    const b = current();
    let next;
    if (holder) { holder.revision(); detach(); }
    const register=url=>{
      if (!next) next = new Map();
      serial = serial % 0xfffffff + 1;
      next.set(serial,url);
      return serial;
    };
    if (groups) {
      for(const entry of groups) if(entry.block)
        writeFormatted(entry.node,formatText(entry.block,props.styles??{},props.selectable,register,hold));
    } else writeFormatted(node,formatText(b,props.styles??{},props.selectable,register,hold));
    links = next;
    if (links) cleanup(()=>links=undefined);
    if (links && !listening) {
      prop(node,"onInputChange",press);
      if (props.contextMenu?.length!==0) textMenu(props,node,token=>links?.get(token),()=>!!links);
      listening=true;
    }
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
    const header=createView();
    bindProp(header,"class",()=>"opacity-0 group-hover:opacity-100 transition-opacity duration-150 "+(props.classes?.codeBlockHeader??""));
    bindProp(header,"style",()=>({position:"absolute",top:6,right:6,flexDirection:"row",alignItems:"center",gap:2,...props.styles?.codeBlockHeader}));
    insert(outer,header);
    each(header, () => props.codeBlockActions ?? [], action => action.id, action => {
      const button = createView();
      prop(button,"role","button");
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
      if (props.renderCodeBlockAction && action().id!=="copy") textRenderer(button,action,props.renderCodeBlockAction);
      else {
        const label=createText();
        bindText(label, () => done() ? "✓" : action().label ?? action().id);
        insert(button,label);
      }
      return button;
    }, true);
  }
  return outer;
}

function markdownFlags(options = {}) {
  return (options.math !== false ? 1 : 0) | (options.frontmatter ? 2 : 0) |
    (options.alerts !== false ? 4 : 0) | (options.preserveLineBreaks ? 8 : 0) |
    (options.links !== false ? 16 : 0) | (options.images !== false ? 32 : 0) | (options.html === false ? 256 : 0);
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
    const options = props.options;
    const markdown=props.markdown;
    const ext=props.extensions;
    const doc=markdown!=null ? undefined : props.html!=null
      ? parseMarkdown(props.html,markdownFlags(options)|128,ext?.length ? JSON.stringify(ext):undefined) : props.document;
    if (doc || !options?.streaming || ext?.length) {
      previous = undefined;
      offset = 0;
      prefix = [];
      return displayBlocks(doc ?? TextView.parse(markdown ?? "",options,ext),props);
    }
    const source = markdown ?? "", next = markdownFlags(options);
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
    const blocks = prefix.length ? prefix.concat(displayBlocks(tail,props)) : displayBlocks(tail,props);
    if (tail._keep) {
      offset += tail._offset;
      prefix = blocks.slice(0,prefix.length+tail._keep);
    }
    return blocks;
  };
}

const textMatch = Symbol();
function textRange(range) {
  const {start,end} = range;
  if (!Number.isInteger(start) || !Number.isInteger(end) || start<0 || end<0 ||
      start>0xffffffff || end>0xffffffff) throw new TypeError("expected unsigned UTF-16 offsets");
  return {start,end};
}

// Count like plainText, including excluded spans (inline code, images,
// formulas). Visit the sorted, disjoint ranges once. Keep the caller's
// indices and the original objects for blocks outside the matches.
function markText(blocks, matches) {
  const ranges = matches.filter(r=>r.end>r.start).sort((a,b)=>a.start-b.start || a.end-b.end);
  let cursor=0, next=0, until=0;
  for (const r of ranges) {
    r.from=Math.max(until,r.start);
    until=Math.max(until,r.end);
  }
  function overlaps(end) {
    while (next<ranges.length && (ranges[next].end<=cursor || ranges[next].from>=ranges[next].end)) next++;
    return next<ranges.length && ranges[next].from<end;
  }
  function inlines(nodes) {
    const out=[];
    for (const n of nodes) {
      if (n.content && n.type!=="custom") {
        out.push({...n,content:inlines(n.content)});
        continue;
      }
      const value = n.type==="text" ? n.text : inlineText([n]);
      const end=cursor+value.length;
      if (n.type!=="text" || !overlaps(end)) out.push(n);
      else {
        let at=0;
        for (let i=next;i<ranges.length && ranges[i].from<end;i++) {
          const r=ranges[i];
          if (r.from>=r.end) continue;
          let a=Math.max(0,r.from-cursor), b=Math.min(value.length,r.end-cursor);
          if (a && /[\udc00-\udfff]/.test(value[a])) a--;
          if (b<value.length && /[\udc00-\udfff]/.test(value[b])) b++;
          a=Math.max(a,at);
          if (b<=a) continue;
          if (a>at) out.push({...n,text:value.slice(at,a)});
          out.push({...n,text:value.slice(a,b),[textMatch]:r});
          at=b;
        }
        if (at<value.length) out.push({...n,text:value.slice(at)});
      }
      cursor=end;
    }
    return out;
  }
  function walk(list,sep) {
    return list.map((b,i)=>{
      if (i) cursor+=sep;
      return block(b);
    });
  }
  function block(b) {
    switch (b.type) {
      case "paragraph": case "heading": return {...b,content:inlines(b.content)};
      case "blockquote": return {...b,children:walk(b.children,2)};
      case "details": {
        const summary=inlines(b.summary);
        if (b.children.length) cursor+=2;
        return {...b,summary,children:walk(b.children,2)};
      }
      case "list": return {...b,items:b.items.map((item,i)=>{
        if (i) cursor++;
        return {...item,children:walk(item.children,1)};
      })};
      case "table": {
        let rowIndex=0;
        const row=cells=>{
          if (cells.length && rowIndex++) cursor++;
          return cells.map((cell,i)=>{
            if (i) cursor++;
            return {...cell,content:inlines(cell.content)};
          });
        };
        return {...b,head:row(b.head),rows:b.rows?.map(row)};
      }
      default: cursor+=blockText(b).length; return b;
    }
  }
  return blocks.map(b=>{
    if (cursor) cursor+=2;
    const end=cursor+blockText(b).length;
    const result=overlaps(end) ? block(b) : b;
    cursor=end;
    return result;
  });
}

function textSearch(props,read) {
  const document=computed(read);
  let ranges=[], of, current;
  const shown=computed(()=>{
    const blocks=document(), given=props.searchMatches ?? [];
    if (given.length!==ranges.length || given.some((r,i)=>r.start!==ranges[i].start || r.end!==ranges[i].end)) {
      ranges=given.map((range,i)=>({...textRange(range),active:i===current,holders:new Set()}));
      of=blocks;
    }
    if (of!==blocks) of=undefined;
    return ranges.length && of ? markText(blocks,ranges) : blocks;
  });
  effect(()=>{
    const index=props.currentSearchMatch;
    if (index===current) return;
    const old=ranges[current], next=ranges[index];
    current=index;
    if (old) old.active=false;
    if (next) next.active=true;
    for (const hit of [old,next])
      if (hit) for (const h of hit.holders) h.revision.set(h.revision.peek()+1);
  });
  return {shown,ranges:()=>ranges};
}

function textRows(props,search) {
  const rows=[], pending=new Set();
  let alive=true;
  cleanup(()=>{
    alive=false;
    for (const frame of pending) cancelAnimationFrame(frame);
    pending.clear();
    rows.length=0;
  });
  function revealRange(range) {
    if (!alive) return;
    const {start,end}=textRange(range);
    const frame=requestAnimationFrame(()=>{
      pending.delete(frame);
      if (!alive) return;
      const blocks=search.shown();
      for (const hit of search.ranges()) {
        if (hit.start>=Math.max(end,start+1) || hit.end<=start) continue;
        for (const h of hit.holders) if (h.ref) return h.ref.reveal({vertical:"center"});
      }
      let offset=0;
      for (let i=0;i<blocks.length;i++) {
        if (offset) offset+=2;
        offset+=blockText(blocks[i]).length;
        if (start<offset || i===blocks.length-1) return rows[i]?.reveal({vertical:"center"});
      }
    });
    pending.add(frame);
  }
  let reported;
  async function selectedText(options) {
    if (!alive || !reported?.text) return "";
    const format=options?.format??"plain";
    if (format==="plain") return reported.text;
    if (format!=="html" && format!=="markdown") throw new TypeError("unknown selection format");
    return untracked(()=>formatSelection(props,search.shown(),reported,format));
  }
  return {rows,methods:{revealRange,selectedText},record:e=>reported={text:e.text,start:e.start}};
}

export function TextView(props) {
  const blocks=blockReader(props);
  const read="onTaskPress" in props ? ()=>numberTasks(blocks()) : blocks;
  const search="searchMatches" in props ? textSearch(props,read)
    : {shown:props.ref ? computed(read) : read,ranges:()=>[]};
  const refs=props.ref ? textRows(props,search) : null;
  const view = root(props, () => [__nsh_classes(props), props.classes?.root].join(" "),
    () => ({gap:8, ...props.styles?.root, ...flattenStyle(props.style)}),null,null,null,refs?.methods);
  if (props.contextMenu?.some(item=>item.id!=="openLink" && item.id!=="copyLink")) textMenu(props,view);
  if (refs || "onSelectionChange" in props) prop(view,"onSelectionChange",({text,start,bounds,pageBounds,dragging})=>{
    const event={text,start,bounds,pageBounds,dragging};
    refs?.record(event);
    props.onSelectionChange?.(event);
  });
  each(view, search.shown, textKeys(props), (block,index) => {
    const node=textBlock(props,block);
    if (refs) {
      const i=index();
      let held;
      prop(node,"ref",ref=>{
        if (ref) refs.rows[i]=held=ref;
        else if (refs.rows[i]===held) delete refs.rows[i];
      });
    }
    return node;
  }, true);
  if ("streamingCaret" in props)
    cond(view, () => !!props.options?.streaming, () => props.streamingCaret);
  return view;
}

TextView.parse = (source, options, extensions) =>
  parseMarkdown(options?.streaming ? streamingTail(source) : source, markdownFlags(options),extensions?.length ? JSON.stringify(extensions):undefined);

TextView.parseHtml = (source,extensions) => parseMarkdown(source,markdownFlags()|128,extensions?.length ? JSON.stringify(extensions):undefined);

TextView.plainText = doc => {
  let result = "";
  for (const block of documentBlocks(doc)) {
    if (result) result += "\n\n";
    result += blockText(block);
  }
  return result;
};
