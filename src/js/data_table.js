// Geometry belongs to the engine. Keep one offsets buffer per set of column
// widths and two small mutable axis records per table, including on scroll.
import { tableAxis, tableWidth } from "nsh:rt";
import { Clipboard as tableClipboard } from "nsh";

function tableRange(axis) { return {start:axis[7],end:axis[8]}; }
function tableWindow(from,to) {
  return Array.from({length:Math.max(0,to-from)},(_,i)=>from+i);
}
function tableCellText(data, start, row, column, definition) {
  if (!definition) return "";
  const item = data[row-start];
  const value = Array.isArray(item) ? item[column] : item?.[definition.key];
  return value == null ? "" : String(value);
}
function tableClamp(col, value) {
  const min = Math.max(0,col.minWidth??20);
  return Math.max(min,Math.min(col.maxWidth??1200,Number.isFinite(value) ? value : 120));
}
function tableLayout(defs,width,overrides,fit,order) {
  const byIndex = defs.map((def,index)=>({def,index,key:def.key,
    zone:def.fixed === "right" ? 2 : def.fixed === "left" || def.fixed === true ? 0 : 1,
    grow:overrides.has(def.key) ? 0 : Math.max(0,def.grow??0),
    width:tableClamp(def,overrides.get(def.key)??(def.autoFit ? fit(def,index) : def.width??120))}));
  const cols = byIndex.filter(col=>!col.def.hidden);
  const ranks = order && new Map(order.map((k,i)=>[k,i]));
  cols.sort((a,b)=>a.zone-b.zone || (ranks?.get(a.key)??a.index)-(ranks?.get(b.key)??b.index));
  let space = width, weight = 0;
  for (const col of cols) { space -= col.width; weight += col.grow; }
  while (space > 0.001 && weight > 0) {
    let used = 0;
    const unit = space/weight;
    for (const c of cols) if (c.grow) {
      const wanted = unit*c.grow, delta = tableClamp(c.def,c.width+wanted)-c.width;
      used += delta;
      c.width += delta;
      if (delta < wanted) { weight -= c.grow; c.grow = 0; }
    }
    if (used < 0.001) break;
    space -= used;
  }
  const widths = [0,0,0], zones = [[],[],[]];
  for (const c of cols) {
    c.left = widths[c.zone];
    widths[c.zone] += c.width;
    zones[c.zone].push(c.index);
  }
  const [first,middle,last] = zones;
  const offsets = new Float64Array(middle.length+1);
  middle.forEach((index,i)=>{ offsets[i] = byIndex[index].left; });
  offsets[middle.length] = widths[1];
  return {cols,byIndex,first,middle,last,offsets,widths,total:widths[0]+widths[1]+widths[2]};
}

export function DataTable(props) {
  const defs = computed(()=>props.columns??[]), data = computed(()=>props.data??[]);
  const start = () => props.dataStart??0;
  const count = () => Math.max(0,Math.trunc(props.rowCount??(start()+data().length)));
  const rh = () => Math.max(1,props.rowHeight??32);
  const hh = () => Math.max(0,props.headerHeight??rh());
  const groups = computed(()=>props.groups??[]);
  const headerHeight = () => hh()*(1+groups().length);
  const font = () => props.fontSize??14, mono = () => /Mono|monospace|Menlo/.test(props.fontFamily??"");
  const lead = computed(() => (props.rowHeader??props.cellSelectable) ?
    Math.max(40,String(Math.max(1,count())).length*tableWidth("0000000000",font(),mono())/10) : 0);
  const size = signal({width:0,height:0}), widths = signal(new Map()), order = signal(null);
  const y = new Float64Array(9), x = new Float64Array(9);
  const dx = signal(0), dy = signal(0), shift = signal(0);
  const rowRange = signal({start:0,end:0}), colRange = signal({start:0,end:0});
  const rows = signal([]), columns = signal([]);
  const focus = signal(false), selection = signal(null), hover = signal(null);
  let vertical, horizontal, menu = null, live = true;
  const label = c => c.title??c.key;
  function cellText(r,c) { return tableCellText(data(),start(),r,c,defs()[c]); }
  function fit(def,i) {
    const width = text => tableWidth(text,font(),mono());
    let max = width(label(def))+(def.sortable?20:0);
    const from = Math.max(start(),y[7]-500), to = Math.min(start()+data().length,count(),Math.max(y[8],start())+500);
    for (let r=from;r<to;r++) max = Math.max(max,width(cellText(r,i)));
    return Math.ceil(max+Math.max(0,def.fitPadding??0));
  }
  const layout = computed(()=>tableLayout(defs(),size().width-lead(),widths(),fit,order()));
  const tableWidthPx = () => lead()+layout().total;
  const physicalWidth = () => lead()+layout().widths[0]+extent().w+layout().widths[2];
  const bodyHeight = () => Math.max(0,size().height-headerHeight());
  const xRoom = () => Math.max(0,size().width-lead()-layout().widths[0]-layout().widths[2]);
  const extent = signal({w:0,h:0});
  const same = (a,b) => a.length===b.length && a.every((v,i)=>b[i]===v);
  let previousGrid;
  function update(yPos,xPos) {
    const grid=layout(), n=count();
    y[0]=n*rh(); y[1]=bodyHeight(); y[2]=yPos; y[3]=rh();
    x[0]=grid.widths[1]; x[1]=xRoom(); x[2]=xPos;
    tableAxis(y.buffer);
    tableAxis(x.buffer,grid.offsets.buffer);
    const first = grid.first.length;
    const rc = rowRange.peek(), cc = colRange.peek(), old = extent.peek();
    const changedY = rc.start!==y[7] || rc.end!==y[8];
    const changedX = cc.start!==first+x[7] || cc.end!==first+x[8];
    batch(()=>{
      if (old.w!==x[4] || old.h!==y[4]) extent.set({w:x[4],h:y[4]});
      // The native clip already translates the document. Correct only for
      // scaling beyond the platform extent. Normal scroll costs no row styles.
      dy.set(y[2]-y[6]);
      dx.set(x[2]);
      shift.set(x[2]-x[6]);
      if (changedY) {
        rows.set(y[1] ? tableWindow(Math.max(0,y[7]-4),Math.min(n,y[8]+4)) : []);
        rowRange.set(tableRange(y));
      }
      if (changedX) colRange.set({start:first+x[7],end:first+x[8]});
      if (changedX || previousGrid!==grid) {
        previousGrid=grid;
        const next = [...grid.first,...grid.middle.slice(Math.max(0,x[7]-1),x[8]+1),...grid.last];
        if (!same(columns.peek(),next)) columns.set(next);
      }
    });
  }
  effect(()=>{ update(y[2],x[2]); });
  let more;
  effect(()=>{
    const r=rowRange(), n=count(), ok=props.hasMore && !props.loading;
    if (!ok || r.end<n-(props.loadMoreThreshold??20)) { more=undefined; return; }
    if (n!==more && size().height) { more=n; untracked(()=>props.onLoadMore?.()); }
  });
  effect(()=>{ const r=rowRange(); if (size().height) untracked(()=>props.onVisibleRowsChange?.({range:{...r}})); });
  effect(()=>{ const r=colRange(); if (size().width) untracked(()=>props.onVisibleColumnsChange?.({range:{...r}})); });
  function reveal(a,from,to,scroll,axis,animated) {
    const pos = from<a[6] ? from : to>a[6]+a[1] ? Math.max(0,to-a[1]) : a[6];
    if (pos!==a[6]) scroll?.scrollTo({[axis]:pos/a[5],animated:!!animated});
  }
  function scrollRow(row,animated) {
    if (live && row>=0 && row<count()) reveal(y,row*rh(),(row+1)*rh(),vertical,"y",animated);
  }
  function scrollColumn(key,animated) {
    const c=layout().cols.find(c=>c.key===key);
    if (live && c?.zone===1) reveal(x,c.left,c.left+c.width,horizontal,"x",animated);
  }
  function choose(value,notify=false) {
    if (!live) return;
    const r=value?.range, pos=r?.start??value;
    let next = null;
    if (pos) {
      const row = pos.row, column = pos.column;
      if ((row!=null && !(row>=0 && row<count())) || (column!=null && !defs()[column])) return;
      next = {...(row!=null && {row}),...(column!=null && {column})};
      if (r) next.range={start:{...r.start},end:{...r.end}};
      if (row!=null) scrollRow(row);
      if (column!=null) scrollColumn(defs()[column].key);
    }
    selection.set(next);
    if (notify) props.onSelectionChange?.({selection:next});
  }
  if ("selection" in props) effect(()=>{const s=props.selection; untracked(()=>choose(s));});
  function resize(i,value,notify=false) {
    const def=defs()[i];
    if (!live || !def || !Number.isFinite(value)) return;
    const width=tableClamp(def,value);
    widths.set(new Map(widths.peek()).set(def.key,width));
    if (notify) props.onColumnResize?.({key:def.key,width});
    return width;
  }
  function dump(from=start(),to=start()+data().length) {
    const cols=layout().cols;
    const headers=cols.map(c=>label(c.def)), out=[];
    const last=Math.min(to,count(),start()+data().length);
    for(let r=Math.max(start(),from);r<last;r++) out.push(cols.map(c=>cellText(r,c.index)));
    return {headers,rows:out};
  }
  function copy() {
    const s=selection();
    if (!s || !live) return;
    const a=s.range?.start??s,b=s.range?.end??s;
    const from=Math.min(a.row??start(),b.row??start()),limit=start()+data().length-1;
    const end=Math.min(Math.max(a.row??limit,b.row??limit),from+99999);
    const cols=layout().cols.filter(c=>a.column==null || (c.index>=Math.min(a.column,b.column) && c.index<=Math.max(a.column,b.column)));
    const lines=[];
    for(let r=from;r<=end;r++) lines.push(cols.map(c=>cellText(r,c.index)).join("\t"));
    tableClipboard.writeText(lines.join("\n"));
  }
  function setFocus(on) {
    if (!live) return;
    focus.set(on);
    if (on) prop(node,"__focus",true);
  }
  const api = {
    scrollToRow:scrollRow, scrollToColumn:scrollColumn, select:v=>choose(v),
    async selection(){return selection();},
    async visibleRows(){return {...rowRange()};}, async visibleColumns(){return {...colRange()};},
    async columnWidths(){return layout().byIndex.map(c=>c.width);},
    setColumnWidth(key,value){resize(defs().findIndex(d=>d.key===key),value);},
    async fitColumn(key){
      const i=defs().findIndex(d=>d.key===key);
      if (i<0) throw TypeError("Unknown column "+key);
      return resize(i,fit(defs()[i],i));
    },
    async dump(from,to){return dump(from,to);}, copy, focus:()=>setFocus(true), blur:()=>setFocus(false),
    async menuTarget(){return menu;}, clearMenuTarget(){menu=null;}
  };
  const host=Object.getOwnPropertyDescriptors(props);
  delete host.onContextMenu;
  host.ref={value:ref=>{
    if (ref) Object.assign(ref,api);
    publishRef(props.ref,ref);
  }};
  const node=root(Object.defineProperties({},host),
    ()=>[__nsh_classes(props),props.classes?.root].join(" "),
    ()=>({overflow:"hidden",...flattenStyle(props.style),...props.styles?.root}));
  cleanup(()=>{live=false; vertical=horizontal=null;});
  prop(node,"role","grid");
  prop(node,"focusable",true);
  prop(node,"onFocus",()=>{focus.set(true);props.onFocus?.();});
  prop(node,"onBlur",()=>{focus.set(false);props.onBlur?.();});
  prop(node,"onLayout",e=>{size.set(e.bounds.size);props.onLayout?.(e);});
  const classes=(...names)=>names.filter(Boolean).map(n=>props.classes?.[n]).filter(Boolean).join(" ");
  const styles=(...names)=>Object.assign({},...names.filter(Boolean).map(n=>props.styles?.[n]));
  const cellClasses=computed(()=>{
    const map=new Map();
    for (const value of props.cellClasses??[]) map.set(value.row+":"+value.column,value.class);
    return map;
  });
  function contains(r,c) {
    const s=selection();
    if (!s) return false;
    if (!s.range) return (s.row==null||s.row===r) && (s.column==null||s.column===c);
    const a=s.range.start,b=s.range.end;
    return r>=Math.min(a.row,b.row) && r<=Math.max(a.row,b.row) &&
      c>=Math.min(a.column,b.column) && c<=Math.max(a.column,b.column);
  }
  function key(key) {
    const s=selection(), n=count();
    if (!n) return;
    if (key==="enter") { if (s?.row!=null) props.onRowActivate?.({row:s.row}); return; }
    if (key==="escape") { if (s) choose(null,true); return; }
    const shift=key.startsWith("shift+");
    if (shift) key=key.slice(6);
    let row=s?.range?.end.row??s?.row, col=s?.range?.end.column??s?.column;
    const move=(v,by,length)=>v==null ? (by<0 ? length-1 : 0) :
      (props.loopSelection===false||Math.abs(by)>1 ? Math.max(0,Math.min(length-1,v+by)) : (v+by+length)%length);
    if (key==="left"||key==="right") {
      if (!props.cellSelectable && props.columnSelectable===false) return;
      const allowed=layout().cols.filter(c=>c.def.selectable!==false);
      if (!allowed.length) return;
      const current=allowed.findIndex(c=>c.index===col);
      col=allowed[move(current<0?null:current,key==="right"?1:-1,allowed.length)].index;
      row=props.cellSelectable ? row??0 : undefined;
    } else {
      if (props.rowSelectable===false && !props.cellSelectable) return;
      const page=Math.max(1,Math.floor(bodyHeight()/rh()));
      row=key==="home" ? 0 : key==="end" ? n-1 : move(row,{down:1,up:-1,pageup:-page,pagedown:page}[key],n);
      col=props.cellSelectable && (!lead()||col!=null) ? col??0 : undefined;
    }
    const pos={row,column:col};
    if (shift && props.cellRangeSelectable && col!=null && s?.column!=null && s.row!=null)
      choose({range:{start:s.range?.start??s,end:pos}},true);
    else if (row!==s?.row || col!==s?.column || s?.range) choose(pos,true);
  }
  cond(node,focus,()=>{
    const keys={};
    for (const k of ["up","down","left","right","pageup","pagedown","home","end","enter","escape"]) {
      keys[k]=()=>key(k);
      if (props.cellRangeSelectable && k!=="escape" && k!=="enter") keys["shift+"+k]=()=>key("shift+"+k);
    }
    keymap.bind(keys,{when:"notEditing",repeat:true,overFocused:true});
    keymap.bind("cmd+c",copy,{when:"notEditing",overFocused:true});
  },null,true);
  // AppKit counts clicks across the whole surface. NSH counts only a
  // consecutive streak on the same logical cell, row header or title.
  let lastRow, lastColumn, lastClicks=0;
  function pressEvent(row,column,e) {
    let clicks=e.clickCount;
    if (clicks) {
      clicks=clicks>1 && row===lastRow && column===lastColumn ? Math.min(lastClicks+1,clicks) : 1;
      lastRow=row; lastColumn=column; lastClicks=clicks;
    }
    return {column,clicks,shift:e.modifiers.shift,control:e.modifiers.control,
      alt:e.modifiers.alt,platform:e.modifiers.platform};
  }
  function press(r,c,e) {
    setFocus(true);
    const event=pressEvent(r,c,e);
    const enabled=props.selectOnModifierPress!==false || !(event.shift||event.platform||event.control);
    if (enabled && c!=null && props.cellSelectable) {
      if (defs()[c].selectable!==false) {
        const s=selection();
        if (props.cellRangeSelectable && event.shift && s?.column!=null && s.row!=null)
          choose({range:{start:s.range?.start??s,end:{row:r,column:c}}},true);
        else if (!lead() && s?.row===r && s.column===c && !s.range && props.rowSelectable!==false && event.clicks===1)
          choose({row:r},true);
        else choose({row:r,column:c},true);
      }
    } else if (enabled && props.rowSelectable!==false) choose({row:r},true);
    props.onRowPress?.({row:r,...event});
    if (event.clicks===2) props.onDoublePress?.({target:c==null ? {row:r} : {row:r,column:c}});
  }
  function heading(c,e) {
    setFocus(true);
    if (props.columnSelectable!==false && defs()[c].selectable!==false) choose({column:c},true);
    const event=pressEvent(undefined,c,e);
    props.onColumnPress?.(event);
    if (event.clicks===2) props.onDoublePress?.({target:{column:c}});
  }
  function contextMenu(view,row,column) {
    if (!props.onContextMenu) return;
    prop(view,"onContextMenu",e=>{
      menu={row,column};
      props.onContextMenu({...menu,x:e.pageX,y:e.pageY});
    });
  }
  function left(c,head) {
    const col=layout().byIndex[c];
    if (!col) return 0;
    const [first,,last]=layout().widths;
    if (col.zone===0) return (head?0:dx())+lead()+col.left;
    if (col.zone===2) return (head?0:dx())+Math.min(tableWidthPx(),size().width)-last+col.left;
    return lead()+first+col.left+shift()-(head?dx():0);
  }
  function text(parent,read,extra) {
    const t=createText("");
    bindText(t,read);
    bindProp(t,"style",()=>({fontSize:font(),fontFamily:props.fontFamily,numberOfLines:1,...extra?.()}));
    insert(parent,t);
    return t;
  }
  function renderSlot(parent,make,render,row) {
    // A renderer may read another field of the held row. Compare its
    // identity once per cell, without serializing arbitrary application data.
    const slot=part(parent,null,()=>({flex:1}));
    let previous, source;
    each(slot,()=>{
      const next=make(), item=row?.();
      if (item!==source || !previous || Object.keys(next).some(k=>next[k]!==previous[k])) {
        previous=next;
        source=item;
      }
      return [previous];
    },value=>value,value=>render(value));
  }
  function bodyCell(r,c) {
    const cell=createView(), def=()=>defs()[c]??{};
    const selected=()=>contains(r,c), col=()=>layout().byIndex[c];
    const read=()=>cellText(r,c);
    prop(cell,"role","cell");
    prop(cell,"onPress",e=>press(r,c,e));
    contextMenu(cell,r,c);
    bindProp(cell,"class",()=>{
      const d=def(), value=(d.positiveClass||d.negativeClass)?read():"";
      const sign=/^[-−]/.test(value)?d.negativeClass:(/^\+/.test(value)||+value>0)?d.positiveClass:null;
      return [classes("cell",selected()&&"cellSelected"),d.cellClass,sign,cellClasses().get(r+":"+c)].join(" ");
    });
    bindProp(cell,"style",()=>({position:"absolute",overflow:"hidden",left:left(c,false),top:0,
      width:col()?.width??0,height:rh(),zIndex:col()?.zone===1?0:1,flexDirection:"row",alignItems:"center",
      justifyContent:def().align==="end"?"flex-end":def().align==="center"?"center":"flex-start",
      ...styles("cell",selected()&&"cellSelected")}));
    if (props.renderCell) renderSlot(cell,
      ()=>({row:r,column:c,key:def().key,text:read(),selected:selected()}),props.renderCell,
      ()=>data()[r-start()]);
    else text(cell,read);
    return cell;
  }
  const body=element("scroll"), strip=element("scroll"), sheet=createView();
  prop(body,"ref",ref=>{vertical=ref;},"scroll");
  prop(strip,"ref",ref=>{horizontal=ref;},"scroll");
  prop(strip,"horizontal",true);
  prop(body,"onScroll",e=>update(e.offset.y,x[2]));
  prop(strip,"onScroll",e=>update(y[2],e.offset.x));
  mountScrollbar(body,{get scrollbar(){return props.verticalScrollbar??props.scrollbar;}});
  mountScrollbar(strip,{horizontal:true,get scrollbar(){return props.horizontalScrollbar??props.scrollbar;}});
  bindProp(body,"style",()=>({position:"absolute",left:0,right:0,top:headerHeight(),bottom:0}));
  bindProp(strip,"style",()=>({width:size().width,height:extent().h}));
  bindProp(sheet,"style",()=>({width:physicalWidth(),height:extent().h}));
  insert(node,body); insert(body,strip); insert(strip,sheet);
  each(sheet,rows,r=>r,r=>{
    const row=createView();
    const names=()=>["row",props.stripe&&r%2&&"rowOdd",hover()===r&&"rowHover",selection()?.row===r&&"rowSelected"];
    prop(row,"role","row");
    prop(row,"onMouseEnter",()=>hover.set(r));
    prop(row,"onMouseLeave",()=>{if(hover()===r) hover.set(null);});
    bindProp(row,"class",()=>[classes(...names()),props.rowClasses?.[r-start()]].join(" "));
    bindProp(row,"style",()=>({position:"absolute",top:r*rh()+dy(),left:0,width:physicalWidth(),height:rh(),...styles(...names())}));
    cond(row,()=>lead()>0,()=>{
      const header=createView();
      bindProp(header,"style",()=>({position:"absolute",width:lead(),height:rh(),left:dx(),zIndex:2,...styles("rowHeader")}));
      bindProp(header,"class",()=>classes("rowHeader"));
      prop(header,"onPress",e=>press(r,undefined,e));
      text(header,()=>String(r+1));
      return header;
    });
    each(row,columns,c=>c,c=>bodyCell(r,c));
    return row;
  });
  const header=part(node,()=>classes("header"),()=>({position:"absolute",left:0,right:0,top:0,
    height:headerHeight(),overflow:"hidden",...styles("header")}));
  each(header,groups,group=>group,group=>{
    const line=createView();
    bindProp(line,"style",()=>({position:"absolute",left:lead()-dx(),top:groups().indexOf(group)*hh(),
      height:hh(),flexDirection:"row"}));
    let start=0;
    for(const item of group) {
      const a=start,b=start+=Math.max(1,item.span??1);
      const child=part(line,()=>classes("groupCell"),()=>({height:hh(),
        width:layout().cols.slice(a,b).reduce((sum,c)=>sum+c.width,0),...styles("groupCell")}));
      text(child,()=>item.label);
    }
    return line;
  });
  function moveColumn(c,delta) {
    const {cols,byIndex}=layout(), col=byIndex[c];
    const from=cols.indexOf(col), direction=Math.sign(delta);
    let to=from,remaining=Math.abs(delta);
    while (direction && cols[to+direction]?.zone===col.zone) {
      const w=cols[to+direction].width;
      if (remaining<w/2) break;
      remaining-=w;
      to+=direction;
    }
    if (from===to) return;
    const keys=cols.map(k=>k.key);
    keys.splice(to,0,...keys.splice(from,1));
    order.set(keys);
    props.onColumnMove?.({key:col.key,from,to,order:keys});
  }
  each(header,columns,c=>c,c=>{
    const cell=createView(), def=()=>defs()[c]??{}, col=()=>layout().byIndex[c];
    const sorted=()=>props.sort?.key===def().key?props.sort?.direction:null;
    const names=()=>["headerCell",sorted()&&"headerCellSorted",selection()?.column===c&&"headerCellSelected"];
    prop(cell,"role","columnheader");
    prop(cell,"onPress",e=>heading(c,e));
    contextMenu(cell,undefined,c);
    bindProp(cell,"class",()=>[classes(...names()),def().headerClass].join(" "));
    bindProp(cell,"style",()=>({position:"absolute",top:groups().length*hh(),left:left(c,true),height:hh(),
      width:col()?.width??0,zIndex:col()?.zone===1?0:1,overflow:"hidden",flexDirection:"row",alignItems:"center",...styles(...names())}));
    if (props.renderHeaderCell) renderSlot(cell,()=>({column:c,key:def().key,title:label(def()),sort:sorted(),
      selected:selection()?.column===c}),props.renderHeaderCell);
    else text(cell,()=>label(def()));
    cond(cell,()=>!!def().sortable,()=>{
      const button=createView();
      prop(button,"role","button");
      bindProp(button,"testID",()=>"sort:"+def().key);
      bindProp(button,"class",()=>classes("sortIndicator",sorted()==="ascending"?"sortAscending":sorted()==="descending"?"sortDescending":null));
      bindProp(button,"style",()=>({width:20,height:hh(),justifyContent:"center",...styles("sortIndicator")}));
      prop(button,"onPress",()=>{
        const old=sorted(),direction=old==="ascending"?"descending":"ascending";
        props.onSortChange?.({sort:old==="descending"?null:{key:def().key,direction}});
      });
      text(button,()=>sorted()==="ascending"?"↑":sorted()==="descending"?"↓":"↕");
      return button;
    });
    let grab;
    prop(cell,"onTouchStart",e=>{if(props.movableColumns!==false && def().movable!==false) grab=e.pageX;});
    prop(cell,"onTouchEnd",e=>{if (grab!=null && Math.abs(e.pageX-grab)>4) moveColumn(c,e.pageX-grab);grab=null;});
    prop(cell,"onTouchCancel",()=>{grab=null;});
    cond(cell,()=>props.resizableColumns!==false && def().resizable!==false,()=>{
      const handle=createView();
      bindProp(handle,"testID",()=>"resize:"+def().key);
      bindProp(handle,"class",()=>classes("resizeHandle"));
      bindProp(handle,"style",()=>({position:"absolute",right:0,top:0,bottom:0,width:6,...styles("resizeHandle")}));
      let drag;
      prop(handle,"onTouchStart",e=>{e.stopPropagation();drag={x:e.pageX,width:col().width};});
      prop(handle,"onTouchMove",e=>{if (drag) resize(c,drag.width+e.pageX-drag.x);});
      prop(handle,"onTouchEnd",e=>{if (drag) resize(c,drag.width+e.pageX-drag.x,true);drag=null;});
      prop(handle,"onTouchCancel",()=>{if (drag) resize(c,drag.width);drag=null;});
      return handle;
    });
    return cell;
  });
  function overlay(value) {
    const box=createView();
    bindProp(box,"class",()=>classes("empty"));
    bindProp(box,"style",()=>({position:"absolute",left:0,right:0,top:headerHeight(),bottom:0,...styles("empty")}));
    content(box,typeof value==="function"?value():value);
    return box;
  }
  cond(node,()=>!!props.loading && "loadingView" in props,()=>overlay(props.loadingView));
  cond(node,()=>!props.loading && !count() && "empty" in props,()=>overlay(props.empty));
  return node;
}
