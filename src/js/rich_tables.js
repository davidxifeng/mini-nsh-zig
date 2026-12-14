// A table owns its relative cell map. Absolute positions can change when
// typing above a table without invalidating its grid or column tracks.
export const RichTable = richBuiltin("table","node");
export const RichTableRow = richBuiltin("tableRow","node");
export const RichTableHeader = richBuiltin("tableHeader","node");
export const RichTableCell = richBuiltin("tableCell","node");
const richTableCommand = (op,args) => ({type:"table",op,args});
export const insertTable = options => richTableCommand("insertTable",options);
export const addColumnBefore = () => richTableCommand("addColumnBefore");
export const addColumnAfter = () => richTableCommand("addColumnAfter");
export const deleteColumn = () => richTableCommand("deleteColumn");
export const addRowBefore = () => richTableCommand("addRowBefore");
export const addRowAfter = () => richTableCommand("addRowAfter");
export const deleteRow = () => richTableCommand("deleteRow");
export const deleteTable = () => richTableCommand("deleteTable");
export const mergeCells = () => richTableCommand("mergeCells");
export const splitCell = () => richTableCommand("splitCell");
export const mergeOrSplit = () => richTableCommand("mergeOrSplit");
export const toggleHeaderColumn = () => richTableCommand("toggleHeaderColumn");
export const toggleHeaderRow = () => richTableCommand("toggleHeaderRow");
export const toggleHeaderCell = () => richTableCommand("toggleHeaderCell");
export const goToNextCell = () => richTableCommand("goToNextCell");
export const goToPreviousCell = () => richTableCommand("goToPreviousCell");
export const fixTables = () => richTableCommand("fixTables");
export const setCellSelection = options => richTableCommand("setCellSelection",options);
export const moveTableRow = options => richTableCommand("moveTableRow",options);
export const moveTableColumn = options => richTableCommand("moveTableColumn",options);
export const setColumnWidth = options => richTableCommand("setColumnWidth",options);
export const setRowHeight = options => richTableCommand("setRowHeight",options);
export const setCellAttribute = (key,value) => richTableCommand("setCellAttribute",{key,value});

const richMaps = new WeakMap();
const richCell = header => richContainer(header ? "tableHeader" : "tableCell",[{type:"paragraph"}]);
function richGrid(table,types) {
  if (richMaps.has(table)) return richMaps.get(table);
  const rows = table.content, grid = rows.map(()=>[]), cells = [], widths = [];
  let pos = 1, width = 0;
  for (let r=0;r<rows.length;r++) {
    let c = 0;
    ++pos;
    for (const node of rows[r].content ?? []) {
      while (grid[r][c]) ++c;
      const w = node.attrs?.colspan ?? 1, h = node.attrs?.rowspan ?? 1;
      if (!Number.isInteger(w) || !Number.isInteger(h) || w < 1 || h < 1 ||
          h+r > rows.length || (w+c)*rows.length > 1000000) throw RangeError("Invalid table span");
      const end = pos+richNodeSize(node,types);
      const cell = {node,pos,end,r,c,w,h};
      cells.push(cell);
      for (let i=c;i<c+w;i++) {
        if (node.attrs?.colwidth?.[i-c] > 0) widths[i] ??= node.attrs.colwidth[i-c];
        for (let j=r;j<r+h;j++) {
          if (grid[j][i]) throw Error("Overlapping cells");
          grid[j][i] = cell;
        }
      }
      c += w;
      pos = end;
    }
    ++pos;
    width = Math.max(width,c);
  }
  widths.length = width;
  const map = {grid,cells,width,widths};
  richMaps.set(table,map);
  return map;
}

function richCellSelection(anchor,head) {
  return {...richSelection(anchor,head),type:"cell",kind:"cell",anchorCell:anchor,headCell:head,empty:false};
}
function richTableEdit(session,{op,args={}}) {
  const {containers,rows} = session.index;
  const {from,to} = session.selection;
  if (!session.tableOptions) throw TypeError("Table extension required");
  const replace = (node,next,selection) => ({doc:richRewrite(session._doc,new Map([[node,next]])),selection});
  if (op === "insertTable") {
    const height = args.rows ?? 3, width = args.cols ?? 3;
    if (![width,height].every(n=>Number.isInteger(n) && n>0) || width*height > 1000000) return null;
    const row = richRow(rows,from);
    if (!row || row.atom || from < row.from || to > row.to) return null;
    const table = richContainer("table",Array.from({length:height},(_,r) =>
      richContainer("tableRow",Array.from({length:width},()=>richCell(!r && args.withHeaderRow !== false)))));
    const blocks = [];
    let start = row.from-1;
    if (row.from < from) {
      blocks.push({...row.node,content:richSlice(row,row.from,from)});
      start += from-row.from+2;
    }
    blocks.push(table);
    if (to < row.to) blocks.push({...row.node,content:richSlice(row,to,row.to)});
    return replace(row.node,blocks,richSelection(start+4));
  }

  const anchor = args.anchorCell ?? session.selection.anchor;
  const head = args.headCell ?? (args.anchorCell == null ? session.selection.head : anchor);
  let table = args.table != null ? session.position(args.table).child : session.position(anchor).parent;
  while (table && table.type !== "table") table = containers.get(table)?.parent;
  if (!table) return null;
  const start = containers.get(table).pos;
  const {cells,width,grid,widths} = richGrid(table,session.atomTypes);
  const around = pos => cells.find(cell=>start+cell.pos <= pos && start+cell.end > pos);
  const a = around(anchor) ?? (args.table != null ? cells[0] : null);
  const b = around(head) ?? a;
  if (!a || !b) return null;
  const select = selection => ({doc:session._doc,selection});
  if (op === "setCellSelection") {
    if (anchor !== start+a.pos || head !== start+b.pos) return null;
    return select(richCellSelection(anchor,head));
  }
  if (op === "goToNextCell" || op === "goToPreviousCell") {
    const cell = cells[cells.indexOf(b)+(op === "goToNextCell" ? 1 : -1)];
    return cell ? select(richSelection(start+cell.pos+2)) : null;
  }
  const top = Math.min(a.r,b.r), bottom = Math.max(a.r+a.h,b.r+b.h);
  const left = Math.min(a.c,b.c), right = Math.max(a.c+a.w,b.c+b.w);
  const height = grid.length;
  const omit = () => replace(table,containers.get(table).parent.content.length > 1 ? [] : {type:"paragraph"},
    richSelection(Math.max(1,start ? start-1 : 1)));
  if (op === "deleteTable" || (op === "deleteColumn" && right-left === width) ||
      (op === "deleteRow" && bottom-top === height)) return omit();

  const slots = grid.map(line=>Array.from({length:width},(_,i)=>line[i]?.node));
  const rowNodes = table.content.slice(), cols = Array.from(widths);
  const header = n => n?.type === "tableHeader";
  let focus = a.node, targetR = a.r, targetC = a.c;
  const selected = () => new Set(slots.slice(top,bottom).flatMap(s=>s.slice(left,right)));
  const change = updates => {
    if (updates.has(focus)) focus = updates.get(focus);
    for (const line of slots) for (let i=0;i<line.length;i++) line[i] = updates.get(line[i]) ?? line[i];
  };
  if (op === "mergeCells" || op === "mergeOrSplit" && a !== b) {
    if (a === b || session.selection.type !== "cell") return null;
    const set = selected(), content = [];
    for (const cell of cells) if (set.has(cell.node)) {
      if (cell.r < top || cell.c < left || cell.r+cell.h > bottom || cell.c+cell.w > right) return null;
      if (cell.node.content?.length !== 1 || cell.node.content[0].content?.length) content.push(...cell.node.content);
    }
    focus = {...slots[top][left],content:content.length ? content : [{type:"paragraph"}]};
    for (let i=top;i<bottom;i++) slots[i].fill(focus,left,right);
  } else if (op === "splitCell" || op === "mergeOrSplit") {
    if (a.h === 1 && a.w === 1) return null;
    for (let r=a.r;r<a.r+a.h;r++) for (let c=a.c;c<a.c+a.w;c++)
      if (r !== a.r || c !== a.c) slots[r][c] = richCell(header(a.node));
  } else if (op === "deleteColumn") {
    for (const line of slots) line.splice(left,right-left);
    cols.splice(left,right-left);
  } else if (op === "deleteRow") {
    slots.splice(top,bottom-top);
    rowNodes.splice(top,bottom-top);
  } else if (op === "addRowBefore" || op === "addRowAfter") {
    const i = op === "addRowBefore" ? top : bottom;
    slots.splice(i,0,Array.from({length:width},(_,c) => {
      const prev = slots[i-1]?.[c], next = slots[i]?.[c];
      return prev && prev === next ? prev : richCell(header(prev ?? next) && header(next ?? prev));
    }));
    rowNodes.splice(i,0,{type:"tableRow"});
  } else if (op === "addColumnBefore" || op === "addColumnAfter") {
    const i = op === "addColumnBefore" ? left : right;
    for (const line of slots) {
      const prev = line[i-1], next = line[i];
      line.splice(i,0,prev && prev === next ? prev : richCell(header(prev ?? next) && header(next ?? prev)));
    }
    cols.splice(i,0,undefined);
  } else if (op.startsWith("toggleHeader")) {
    const nodes = op === "toggleHeaderRow" ? slots[0] : op === "toggleHeaderColumn" ? slots.map(s=>s[0]) : [...selected()];
    const type = nodes.every(header) ? "tableCell" : "tableHeader";
    change(new Map(nodes.map(n=>[n,{...n,type}])));
  } else if (op === "setCellAttribute") {
    const updates = new Map();
    for (const node of selected()) {
      if (args.key === "colwidth") {
        const cell = cells.find(c=>c.node === node);
        for (let i=0;i<cell.w;i++) cols[cell.c+i] = args.value?.[i];
      } else {
        if (args.key === "rowspan" || args.key === "colspan") return null;
        updates.set(node,{...node,attrs:{...node.attrs,[args.key]:args.value}});
      }
    }
    change(updates);
  } else if (op === "setColumnWidth") {
    if (!Number.isInteger(args.col) || args.col < 0 || args.col >= width) return null;
    cols[args.col] = args.width;
  } else if (op === "setRowHeight") {
    const row = rowNodes[args.row];
    if (!row) return null;
    rowNodes[args.row] = {...row,attrs:{...row.attrs,height:args.height ?? null}};
  } else if (op === "moveTableRow" || op === "moveTableColumn") {
    const {from:i,to:j} = args;
    const isRow = op === "moveTableRow";
    if (![i,j].every(x=>Number.isInteger(x) && x>=0 && x<(isRow ? height : width)) || i === j) return null;
    const move = arr => arr.splice(j,0,...arr.splice(i,1));
    if (isRow) { move(rowNodes); move(slots); }
    else { move(cols); slots.forEach(move); }
    if (args.select !== false) focus = isRow ? slots[j][0] : slots[0][j];
  } else if (op === "fixTables") {
    let fixed = false;
    for (const line of slots) for (let c=0;c<width;c++) if (!line[c]) {
      line[c] = richCell(false);
      fixed = true;
    }
    if (!fixed) return null;
  } else throw TypeError("Unknown table command "+op);

  // Convert the edited occupancy map back to rectangular spans. Reject
  // moves that would split a merged cell into disconnected pieces.
  const seen = new Set();
  for (let r=0;r<slots.length;r++) {
    const line = slots[r], content = [];
    for (let c=0;c<line.length;c++) {
      const n = line[c];
      if (!n) return null;
      if (n === line[c-1] || n === slots[r-1]?.[c]) continue;
      if (seen.has(n)) return null;
      seen.add(n);
      if (n === focus) { targetC = c; targetR = r; }
      let w=1,h=1;
      while (line[c+w] === n) ++w;
      while (slots[r+h]?.[c] === n) ++h;
      const sizes = cols.slice(c,c+w);
      const colwidth = sizes.some(s=>s>0) ? sizes.map(s=>s ?? 0) : null;
      const prev = n.attrs;
      if (w === (prev?.colspan ?? 1) && h === (prev?.rowspan ?? 1) &&
          JSON.stringify(colwidth) === JSON.stringify(prev?.colwidth ?? null)) content.push(n);
      else content.push({...n,attrs:{...prev,colspan:w,rowspan:h,colwidth}});
    }
    const prior = rowNodes[r];
    if (prior.content?.length !== content.length || content.some((n,i)=>n !== prior.content[i]))
      rowNodes[r] = {...prior,content};
  }
  const next = {...table,content:rowNodes};
  const mapped = richGrid(next,session.atomTypes);
  const slot = mapped.grid[Math.min(targetR,slots.length-1)][Math.min(targetC,cols.length-1)];
  if (!slot) return null;
  if ((op === "moveTableRow" || op === "moveTableColumn") && args.select !== false) {
    const col = op === "moveTableColumn";
    const first = col ? mapped.grid[0][args.to] : mapped.grid[args.to][0];
    const last = col ? mapped.grid.at(-1)[args.to] : mapped.grid[args.to].at(-1);
    if (first && last) return replace(table,next,richCellSelection(start+first.pos,start+last.pos));
  }
  return replace(table,next,richSelection(start+slot.pos+2));
}

// TextKit reserves one attachment for a table. Keep the real paragraphs
// and marks in the document index for selection, search and editing.
function richProjection(index) {
  const tableRows = new Map();
  let first;
  for (const row of index.rows) {
    let ancestor = row.parent, table;
    while (ancestor) {
      if (ancestor.type === "table") table = ancestor;
      ancestor = index.containers.get(ancestor)?.parent;
    }
    if (!table) continue;
    const extent = index.containers.get(table);
    if (!first || first.node !== table) {
      first = {node:table,from:extent.pos,to:extent.end+1,offset:0,table:true,text:"\ufffc"};
    }
    tableRows.set(row,first);
  }
  if (!tableRows.size) return;
  const rows = [], atoms = new Map(), tables = new Map();
  let offset = 0;
  for (const r of index.rows) {
    const table = tableRows.get(r);
    if (table) {
      if (table === rows.at(-1)) continue;
      table.offset = offset;
      tables.set(offset,table);
      rows.push(table);
      offset += 2;
    } else {
      if (index.atoms.size) for (let i=0; i<r.text.length; i++) {
        const entry = index.atoms.get(r.offset+i);
        if (entry) atoms.set(offset+i,entry);
      }
      rows.push({...r,offset});
      offset += r.text.length+1;
    }
  }
  index.display = {rows,atoms,tables,text:rows.map(r=>r.text).join("\n")};
}

// Track geometry for the rendered table. A move reads existing cell frames
// and never remeasures the document or rebuilds the table map.
function richTableGrips(owner,scroll,current,session,props,map,selection,editable) {
  const frames = new WeakMap(), hover = signal(null), held = signal(null);
  const width = signal(0), dx = signal(0), moved = signal(0);
  const preview = signal(null);
  const containing = pos => {
    const offset = pos-current().from;
    if (offset < 0 || pos >= current().to) return null;
    return map().cells.find(c=>offset>=c.pos && offset<c.end);
  };
  const active = computed(()=>editable() ? held() ?? hover() ?? containing(selection().head) : null);
  const region = computed(()=>{
    const s=selection();
    if (s.type !== "cell") return null;
    const a=containing(s.anchor),b=containing(s.head);
    return a && b && {left:Math.min(a.c,b.c),right:Math.max(a.c+a.w,b.c+b.w),
      top:Math.min(a.r,b.r),bottom:Math.max(a.r+a.h,b.r+b.h)};
  });
  prop(scroll,"onLayout",e=>width.set(e.bounds.size.width));
  prop(scroll,"onScroll",e=>{dx.set(e.offset.x); props.onTableScroll?.();});
  prop(scroll,"onMouseLeave",e=>{
    // A grip straddles the viewport edge. Moving onto its outer half
    // must not hide it before the press arrives.
    const cell=hover.peek();
    if (!cell) return;
    const x=e.position.x, y=e.position.y+current().y;
    for (const col of [true,false]) {
      const b=box(cell,col);
      if (b && x>=b.left && x<b.left+b.width && y>=b.top && y<b.top+b.height) return;
    }
    hover.set(null);
  });

  function box(cell,col) {
    moved();
    const b=frames.get(cell);
    if (!b) return null;
    const top=current().y;
    if (!col) return {left:-6,top:top+b.origin.y+b.size.height/(2*cell.h)-12,width:12,height:24};
    const center=b.origin.x+b.size.width/(2*cell.w)-dx();
    const left=Math.max(0,center-12), right=Math.min(width(),center+12);
    return left<right ? {left,top:top-6,width:right-left,height:12} : null;
  }
  // Reuse the same track boundary for hit testing and the preview,
  // including the subdivisions of a spanning cell.
  function edge(grid,col,cell,i,after) {
    const c=col ? grid[cell.r][i] : grid[i][cell.c], b=frames.get(c);
    if (!b) return;
    const n=after ? i+1 : i;
    return col ? b.origin.x+(n-c.c)*b.size.width/c.w : b.origin.y+(n-c.r)*b.size.height/c.h;
  }
  function grip(col) {
    const area = computed(()=>active() && box(active(),col));
    cond(owner,()=>!!area(),()=>{
      const hit = createView(), bar = createView();
      prop(hit,"testID",col ? "rich-editor-column-grip" : "rich-editor-row-grip");
      bindProp(hit,"style",()=>({position:"absolute",...area(),cursor:"grab",pointerEvents:"box-only",
        alignItems:"center",justifyContent:"center"}));
      bindProp(bar,"class",()=>props.classes?.tableGrip);
      bindProp(bar,"style",()=>({width:col ? Math.min(area()?.width ?? 16,16) : 4,
        height:col ? 4 : 16,borderRadius:2,backgroundColor:"#6b728099",...flattenStyle(props.styles?.tableGrip),pointerEvents:"none"}));
      insert(hit,bar);
      let drag;
      prop(hit,"onTouchStart",e=>{
        e.stopPropagation();
        const cell=active(), b=area();
        if (!cell || !b) return;
        const {grid,width}=map(), table=current().from, index=col ? cell.c : cell.r;
        const first=col ? grid[0][index] : grid[index][0];
        const last=col ? grid.at(-1)[index] : grid[index][width-1];
        if (!first || !last) return;
        held.set(cell);
        drag={x:e.pageX,y:e.pageY,scrollY:current().scrollY,cell,index,table,node:current().node,
          rootX:e.pageX-e.locationX-b.left,rootY:e.pageY-e.locationY-b.top};
        session.run(setCellSelection({anchorCell:table+first.pos,headCell:table+last.pos}));
      });
      function move(e) {
        const d=drag;
        if (!d || d.node!==current().node || d.table!==current().from) return;
        // nsh measures the four-point slop in document coordinates. Only
        // pointer moves update the preview, even if the editor keeps scrolling.
        const x=e.pageX-d.x,y=e.pageY-d.y+current().scrollY-d.scrollY;
        if (!d.moved && Math.hypot(x,y)>=4) d.moved=true;
        if (d.to===undefined && Math.abs(col ? x : y)<4) return;
        const {grid,width}=map();
        const p=col ? e.pageX-d.rootX+dx() : e.pageY-d.rootY-current().y;
        let lo=0, hi=col ? width : grid.length;
        while (lo<hi) {
          const i=(lo+hi)>>>1;
          const start=edge(grid,col,d.cell,i,false);
          if (start===undefined) return;
          if (p>=start) lo=i+1;
          else hi=i;
        }
        const to=Math.max(0,lo-1);
        if (d.to===to) return;
        d.to=to;
        preview.set({col,cell:d.cell,to,after:to>=d.index});
      }
      function cancel() {
        if (!drag) return;
        drag=null;
        preview.set(null);
        held.set(null);
      }
      prop(hit,"onTouchMove",move);
      prop(hit,"onMouseLeave",()=>hover.set(null));
      prop(hit,"onTouchCancel",cancel);
      cleanup(cancel);
      prop(hit,"onTouchEnd",()=>{
        if (!drag) return;
        const d=drag,b=area();
        cancel();
        if (!b || !editable() || d.node!==current().node || d.table!==current().from ||
            !session.index.containers.has(d.node)) return;
        if (!d.moved) {
          props.onTableMenu?.({table:d.table,[col ? "column" : "row"]:d.index,
            bounds:{origin:{x:d.rootX+b.left,y:d.rootY+b.top},size:{width:b.width,height:b.height}}});
        } else if (d.to!==undefined && d.to!==d.index) {
          session.run((col ? moveTableColumn : moveTableRow)({from:d.index,to:d.to,table:d.table}));
        }
      });
      return hit;
    });
  }
  return {
    attach(view,cell) {
      const layout = e=>{
        const c=cell();
        frames.set(c,e.bounds);
        if (active()===c) moved.set(moved.peek()+1);
      };
      bindProp(view,"onLayout",()=>editable() ? layout : undefined);
      prop(view,"onMouseEnter",()=>hover.set(cell()));
    },
    selected(cell) {
      const r=region();
      return r && cell.r<r.bottom && cell.r+cell.h>r.top && cell.c<r.right && cell.c+cell.w>r.left;
    },
    mount() {
      grip(true);
      grip(false);
      cond(owner,()=>!!preview(),()=>{
        const line=createView();
        prop(line,"testID","rich-editor-table-drop");
        bindProp(line,"class",()=>props.classes?.tableDropIndicator);
        bindProp(line,"style",()=>{
          const drop=preview();
          if (!drop) return {};
          const {col,cell,to,after}=drop, {grid}=map();
          const at=edge(grid,col,cell,to,after), last=frames.get(grid.at(-1).at(-1));
          if (at===undefined || !last) return {};
          const x=col ? at-1 : 0, y=col ? 0 : at-1;
          return {position:"absolute",left:x-dx(),top:current().y+y,
            width:col ? 2 : last.origin.x+last.size.width,height:col ? last.origin.y+last.size.height : 2,
            backgroundColor:"#4090ff",...flattenStyle(props.styles?.tableDropIndicator),pointerEvents:"none"};
        });
        return line;
      });
    }
  };
}

function richTableView(current,session,props,resize,selection,editable) {
  const owner = element("region");
  const scroll = element("scroll"), grid = createView();
  const opts = session.tableOptions, min = opts.cellMinWidth ?? 25;
  const map = () => richGrid(current().node,session.atomTypes);
  const height = signal(0);
  prop(scroll,"horizontal",true);
  prop(scroll,"testID","rich-editor-table-scroll");
  const grips = richTableGrips(owner,scroll,current,session,props,map,selection,editable);
  bindProp(scroll,"style",()=>({position:"absolute",left:0,right:0,top:current().y,
    height:height() || Math.max(1,map().grid.length*26+1)}));
  prop(grid,"onLayout",({bounds})=>{
    const h = bounds.size.height;
    if (h > 0 && h !== height.peek()) {
      height.set(h);
      resize(current().node,h);
    }
  });
  bindProp(grid,"style",()=>{
    const cols = Array.from(map().widths);
    const full = opts.fullWidth;
    const growLast = full && cols.every(w=>w>0);
    const tracks = cols.map((w,i)=>{
      if (w > 0) {
        const fixed = Math.max(w,min)+"px";
        return growLast && i === cols.length-1 ? "minmax("+fixed+",auto)" : fixed;
      }
      return full ? "minmax(min-content,auto)" : "fit-content(320px)";
    });
    return {display:"grid",flexShrink:0,alignSelf:"flex-start",
      borderTopWidth:1,borderLeftWidth:1,borderColor:"#9ca3af",...full && {width:"100%"},
      gridTemplateColumns:tracks.join(" "),
      gridTemplateRows:current().node.content.map(row=>row.attrs?.height ? row.attrs.height+"px" : "auto").join(" ")};
  });
  insert(scroll,grid);
  each(grid,()=>map().cells,c=>c.node,cell=>{
    const box = createView(), body = createView(), paragraph = createView(), text = createText("");
    const pos = () => current().from+cell().pos;
    const read = () => richPlain(cell().node.content,session.atomTypes);
    const active = () => grips.selected(cell());
    grips.attach(box,cell);
    prop(box,"role","cell");
    prop(box,"onPress",()=>session.run(setCellSelection({anchorCell:pos()})));
    bindProp(box,"style",()=>{
      const {r,c,w,h,node} = cell();
      return {minWidth:w*min,gridColumnStart:c+1,gridColumnEnd:c+w+1,
        gridRowStart:r+1,gridRowEnd:r+h+1,paddingHorizontal:8,paddingVertical:4,
        borderBottomWidth:1,borderRightWidth:1,borderColor:"#9ca3af",
        backgroundColor:active() ? "#4090ff38" : node.type === "tableHeader" ? "#9ca3af22" : "transparent",
        ...props.styles?.nodes?.[node.type],...active() && props.styles?.selectedCell};
    });
    bindProp(box,"class",()=>[props.classes?.nodes?.[cell().node.type],active() ? props.classes?.selectedCell : ""].join(" "));
    bindText(text,read);
    bindProp(text,"style",()=>({fontSize:props.styles?.content?.fontSize ?? 14,
      fontWeight:cell().node.type === "tableHeader" ? "600" : "400",...props.styles?.nodes?.paragraph}));
    insert(paragraph,text);
    insert(body,paragraph);
    insert(box,body);
    return box;
  },true);
  insert(owner,scroll);
  grips.mount();
  return owner;
}
