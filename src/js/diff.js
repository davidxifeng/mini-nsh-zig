// DiffView has three distinct lifetimes. Recompute the diff for text changes,
// layout for geometry changes, and just the mounted window on scroll.
import { diffRanges, diffMeasure } from "nsh:rt";

function diffStats(before,after,options) {
  const [added,deleted,hunks]=new Uint32Array(diffRanges(before,after,options?.ignoreWhitespace?3:2));
  return {added,deleted,hunks};
}
function diffSide(value) {
  const starts=[0];
  let i=0;
  while (i<value.length) {
    i=value.indexOf("\n",i)+1 || value.length;
    starts.push(i);
  }
  return {value,starts,length:starts.length-1,line(index) {
    if (index==null || index<0 || index>=this.length) return "";
    const end=starts[index+1];
    return value.slice(starts[index],end-(value.charCodeAt(end-1)===10));
  }};
}
function diffTexts(before,after,ignore) {
  const old=diffSide(before), next=diffSide(after);
  const changes=new Uint32Array(diffRanges(before,after,ignore?1:0));
  const hunks=[];
  let added=0,deleted=0;
  for (let i=0;i<changes.length;i+=4) {
    const oldStart=changes[i],oldLines=changes[i+1]-oldStart;
    const newStart=changes[i+2],newLines=changes[i+3]-newStart;
    added+=newLines; deleted+=oldLines;
    hunks.push({index:i/4,oldStart,oldLines,newStart,newLines,file:0});
  }
  return {old,new:next,hunks,stats:{added,deleted,hunks:hunks.length},ignore};
}
function diffReplace(into,from,a,n,b,m) {
  return into.value.slice(0,into.starts[a])+from.value.slice(from.starts[b],from.starts[b+m])+into.value.slice(into.starts[a+n]);
}

// Match similar lines inside small replacements. The grid is bounded by
// the reference's 64-line cap, including for wholly different documents.
function diffPairs(model,h) {
  const n=h.oldLines,m=h.newLines;
  if (!m || !n || n+m===2 || Math.max(n,m)>64) return null;
  function tokens(side,at,count) {
    return Array.from({length:count},(_,i)=>{
      const s=side.line(at+i).trim();
      const words=s.match(/[\p{L}\p{N}_]+|[^\s]/gu)??[];
      return {s,words:words.sort()};
    });
  }
  const a=tokens(model.old,h.oldStart,n),b=tokens(model.new,h.newStart,m);
  const score=new Float32Array((n+1)*(m+1)),steps=new Uint8Array(score.length);
  for (let i=1;i<=n;i++) for (let j=1;j<=m;j++) {
    const {s:x,words:r}=a[i-1],{s:y,words:t}=b[j-1];
    let same=1;
    if (x!==y) {
      let left=0,right=0,k=0,l=0,match=0;
      const limit=Math.min(x.length,y.length);
      while (left<limit && x[left]===y[left]) left++;
      while (right<limit-left && x[x.length-1-right]===y[y.length-1-right]) right++;
      while (k<r.length && l<t.length) {
        if (r[k]===t[l]) {k++;l++;match++;}
        else if (r[k]<t[l]) k++; else l++;
      }
      same=Math.max((left+right)/Math.max(x.length,y.length),2*match/(r.length+t.length||1));
    }
    const p=i*(m+1)+j;
    score[p]=same>=.4?score[p-m-2]+same:-1;
    if (score[p-m-1]>score[p]) {score[p]=score[p-m-1];steps[p]=1;}
    if (score[p-1]>score[p]) {score[p]=score[p-1];steps[p]=2;}
  }
  const anchors=[[n,m]];
  for (let i=n,j=m;i && j;) {
    const step=steps[i*(m+1)+j];
    if (step===0) anchors.push([--i,--j]);
    else if (step===1) i--; else j--;
  }
  const pairs=[];
  let i=0,j=0;
  while (anchors.length) {
    const [x,y]=anchors.pop();
    while (i<x || j<y) pairs.push([i<x?h.oldStart+i++:null,j<y?h.newStart+j++:null]);
    if (x<n) pairs.push([h.oldStart+i++,h.newStart+j++]);
  }
  return pairs;
}

function diffRows(model,split,context,all,expanded) {
  const rows=[];
  let a=0,b=0;
  function same(count) {while (count-->0) rows.push({old:a++,new:b++});}
  for (let gap=0;gap<=model.hunks.length;gap++) {
    const h=model.hunks[gap], count=(h?h.oldStart:model.old.length)-a;
    const first=gap===0,last=!h,extra=expanded.get(gap);
    const top=(first?0:context)+(extra?.down??0),bottom=(last?0:context)+(extra?.up??0);
    if (all || count<=top+bottom+1) same(count);
    else {
      same(top);
      const lines=count-top-bottom;
      rows.push({separator:{gap,lines,first,last}});
      a+=lines; b+=lines;
      same(bottom);
    }
    if (!h) break;
    const pairs=diffPairs(model,h);
    const pos=rows.length;
    if (!split) {
      for (let i=0;i<h.oldLines;i++) rows.push({h,old:a+i});
      for (let j=0;j<h.newLines;j++) rows.push({h,new:b+j});
    }
    const pair=(old,next)=>{
      const link=old!=null && next!=null ? {old,new:next} : null;
      if (split) rows.push({h,old,new:next,link});
      else if (link) {
        rows[pos+old-a].link=link;
        rows[pos+h.oldLines+next-b].link=link;
      }
    };
    if (pairs) for (const [i,j] of pairs) pair(i,j);
    else for (let i=0;i<Math.max(h.oldLines,h.newLines);i++) pair(i<h.oldLines?a+i:null,i<h.newLines?b+i:null);
    rows[pos].actions=h;
    a+=h.oldLines;b+=h.newLines;
  }
  return rows;
}
// Reuse the sparse break map across resizes that leave the column count
// unchanged. No per-line slicing or JS/C crossing during measurement.
function diffMeasureSide(side,columns) {
  if (side.measured?.columns===columns) return side.measured;
  const data=new Uint32Array(diffMeasure(side.value,columns)),lines=new Map();
  for (let i=1;i<data.length;i+=3) {
    const index=data[i],at=data[i+1],spaces=data[i+2];
    let row=lines.get(index);
    if (!row) lines.set(index,row={breaks:[0]});
    if (spaces) (row.tabs??=[]).push(spaces);
    else row.breaks.push(at);
  }
  return side.measured={columns,width:data[0],lines};
}

function diffGeometry(model,rows,props,size) {
  const split=props.layout!=="unified",inset=props.contentInset;
  const font=Math.max(1,props.fontSize||13),height=Math.max(1,props.lineHeight||20);
  const cell=tableWidth("0".repeat(32),font,true)/32;
  const digits=Math.max(2,String(Math.max(model.old.length,model.new.length)).length);
  const number=Math.ceil(cell*digits+.5);
  const gutter=3+(props.lineNumbers===false?0:split?number+16:2*number+24)+(props.indicators==="classic"?cell*2:0);
  const top=Math.max(0,inset?.top||0), left=Math.max(0,inset?.left||0);
  const width=Math.max(0,size.width-left-Math.max(0,inset?.right||0));
  const room=width/(split?2:1)-gutter-16;
  const columns=props.softWrap && room>0 && cell>0?Math.max(1,Math.floor(room/cell)):0;
  const measure={old:diffMeasureSide(model.old,columns),new:diffMeasureSide(model.new,columns)};
  const bounds=[], offsets=new Float64Array(rows.length+1);
  let y=top;
  const notes=new Map();
  if (props.renderAnnotation) for (const entry of props.annotations??[]) {
    const id=entry.side+entry.line;
    if (!notes.has(id)) notes.set(id,[]);
    notes.get(id).push(entry);
  }
  for (let i=0;i<rows.length;i++) {
    const r=rows[i];
    offsets[i]=r.y=y;
    r.height=height;
    if (columns) r.height*=Math.max(measure.old.lines.get(r.old)?.breaks.length??1,measure.new.lines.get(r.new)?.breaks.length??1);
    const old=notes.size && notes.get("old"+r.old),next=notes.size && notes.get("new"+r.new);
    if (old || next) {
      r.notes=[old??[],next??[]];
      r.extra=height*(split?Math.max(...r.notes.map(n=>n.length)):r.notes[0].length+r.notes[1].length);
    }
    y+=r.height+(r.extra||0);
    if (r.h) {
      if (r.actions) bounds.push({index:r.h.index,bounds:{origin:{x:left,y:r.y},size:{width,height:0}}});
      const box=bounds[bounds.length-1].bounds;
      box.size.height=y-box.origin.y;
    }
  }
  offsets[rows.length]=y;
  return {rows,measure,offsets,left,width,split,height,font,number,gutter,cell,bounds,total:y+Math.max(0,inset?.bottom||0)};
}

export function DiffView(props) {
  const viewport=signal({width:0,height:0}),selected=signal(null),visible=signal([]);
  const model=signal(null),revision=signal(0),expanded=new Map();
  const axis=new Float64Array(9),shift=signal(0);
  let expandAll=false,nav=null,anchor=null,scroll,live=true,pending,previous,published;
  let first=-1,end=-1;
  const invalidate=()=>revision.set(revision.peek()+1);
  function replace(before,after,ignore,notify,patch) {
    const prior=model.peek();
    if (prior && prior.ignore===ignore && prior.patch===patch &&
        (patch!=null || prior.old.value===before && prior.new.value===after)) return;
    const collapsed=new Set(prior?.sections?.filter(s=>s.file.collapsed).map(s=>s.file.path));
    const data=patch==null?diffTexts(before,after,ignore):diffPatch(patch,ignore,collapsed);
    nav=null; anchor=null; expanded.clear(); expandAll=false;
    batch(()=>{selected.set(null);model.set(data);});
    if (notify) props.onChange?.({change:{oldValue:before,newValue:after}});
  }
  effect(()=>{
    const before=props.oldValue,after=props.newValue,ignore=!!props.ignoreWhitespace;
    const patch=before==null && after==null ? props.patch??undefined : undefined;
    untracked(()=>replace(before??"",after??"",ignore,false,patch));
  });
  effect(()=>{
    const stats=model()?.stats;
    if (!stats || published && !Object.keys(stats).some(k=>stats[k]!==published[k])) return;
    published=stats;
    untracked(()=>props.onStatsChange?.({stats:{...stats}}));
  });
  const layout=computed(()=>{
    revision();
    const data=model(),size=viewport();
    if (!data || !size.width || !size.height) return;
    const context=Math.max(0,Math.trunc(props.contextLines??3));
    // A different part style or inline mode invalidates the mounted cells.
    props.inline; props.background; props.classes; props.styles; props.fontFamily; props.selectLineOnPress;
    const rows=data.sections?diffFileRows(data,props.layout!=="unified",!!props.renderFileHeader)
      :diffRows(data,props.layout!=="unified",context,props.expandAll || expandAll,expanded);
    return {...diffGeometry(data,rows,props,size),data,size};
  });
  function info(side,line) {
    if (side!=="old" && side!=="new") return null;
    const source=model()?.[side];
    if (!source || !Number.isInteger(line) || line<0 || line>=source.length) return null;
    return diffInfo(model(),side,line);
  }
  function change(index,keep) {
    const data=model(),h=data?.hunks[index];
    if (!live || !h || data.sections) return;
    const {old,new:next,ignore}=data;
    if (keep) replace(diffReplace(old,next,h.oldStart,h.oldLines,h.newStart,h.newLines),next.value,ignore,true);
    else replace(old.value,diffReplace(next,old,h.newStart,h.newLines,h.oldStart,h.oldLines),ignore,true);
  }
  function expand(gap,direction="all",lines=20) {
    if (!live || !Number.isInteger(gap) || gap<0 || gap>model().hunks.length) return;
    const e=expanded.get(gap)??{up:0,down:0};
    if (direction==="all") e.down=Infinity;
    else if (direction==="up" || direction==="down") e[direction]+=Math.max(0,Math.trunc(lines));
    expanded.set(gap,e);
    invalidate();
  }
  function select(r,pressed=false) {
    if (!live) return;
    const start=Math.min(r?.start,r?.end),end=Math.max(r?.start,r?.end);
    const next=info(r?.side,start)?{side:r.side,start,end:Math.min(end,model()[r.side].length-1)}:null;
    if (!pressed) anchor=next && {side:r.side,line:start};
    const was=selected.peek();
    if (was?.side===next?.side && was?.start===next?.start && was?.end===next?.end) return;
    selected.set(next);
    if (pressed) props.onLineSelectionChange?.({range:next && {...next}});
  }
  function press(side,line,e) {
    if (!live || !info(side,line)) return;
    if (!e?.modifiers?.shift || anchor?.side!==side) anchor={side,line};
    select({side,start:anchor.line,end:line},true);
    props.onLineNumberPress?.({line:info(side,line)});
  }
  function offset(y,target=null) {
    if (!live) return;
    nav=target;
    if (!viewport.peek().height || !scroll) {pending={y,target};return;}
    const to=Math.min(Math.max(Number(y)||0,0),Math.max(0,axis[0]-axis[1]));
    scroll.scrollTo({y:to/axis[5],animated:false});
  }
  function collapse(path,state) {
    const file=model()?.sections?.find(s=>s.file.path===path)?.file;
    if (!live || !file || file.collapsed===state) return;
    file.collapsed=state??!file.collapsed;
    invalidate();
    props.onFileToggle?.({file:{...file}});
  }
  function jump(index) {
    const data=model(),file=data?.sections?.[data.hunks[index]?.file]?.file;
    if (file?.collapsed) collapse(file.path,false);
    const target=layout()?.bounds.find(item=>item.index===index);
    if (target) offset(target.bounds.origin.y-Math.max(0,props.contentInset?.top||0),index);
  }
  function navigate(by) {
    const list=layout()?.bounds;
    if (!live || !list?.length) return null;
    const count=list.length,at=list.findIndex(h=>h.index===nav);
    const y=axis[6]+Math.max(0,props.contentInset?.top||0);
    let target;
    if (at>=0) target=list[(at+by+count)%count];
    else if (!by) target=list.find(({bounds:b})=>b.origin.y+b.size.height>y && b.origin.y<y+axis[1]);
    else if (by>0) target=list.find(({bounds:b})=>b.origin.y>y+1)??list[0];
    else {
      for (const h of list) if (h.bounds.origin.y<y-1) target=h;
      target??=list[count-1];
    }
    if (by && target) jump(target.index);
    return target?.index??null;
  }
  const bounds=()=>(layout()?.bounds??[]).map(({index,bounds:b})=>({index,bounds:{origin:{...b.origin},size:{...b.size}}}));
  const methods={
    files:async()=>model().sections?.map(s=>({...s.file}))??[],
    toggleFile:collapse,collapseFile:path=>collapse(path,true),expandFile:path=>collapse(path,false),
    scrollToFile(path) {
      const row=layout()?.rows.find(r=>r.file?.path===path);
      if (row) offset(row.y-Math.max(0,props.contentInset?.top||0));
    },
    stats:async()=>({...model().stats}),hunks:async()=>model().hunks.map(h=>({...h})),hunkBounds:async()=>bounds(),
    nextHunk:async()=>navigate(1),previousHunk:async()=>navigate(-1),currentHunk:async()=>navigate(0),
    goToHunk:jump,revertHunk:i=>change(i,false),acceptHunk:i=>change(i,true),expand,
    expandAll(){if (live) {expandAll=true;invalidate();}},
    collapseAll(){if (live) {expandAll=false;expanded.clear();invalidate();}},
    lineInfo:async(side,line)=>info(side,line),
    selectedLines:async()=>selected() && {...selected()},
    setSelectedLines:r=>select(r),
    async selectedText() {
      const r=selected();
      if (!r) return "";
      const s=model()[r.side];
      return s.value.slice(s.starts[r.start],s.starts[r.end+1]).replace(/\n$/,"");
    },
    setScrollOffset:p=>offset(p.y),scrollOffset:async()=>({x:0,y:axis[6]})
  };
  const node=root(props,null,()=>({overflow:"hidden",...flattenStyle(props.style)}),null,null,null,methods);
  const body=element("scroll"),sheet=createView();
  prop(body,"ref",ref=>{scroll=ref;},"scroll");
  prop(body,"style",{position:"absolute",left:0,right:0,top:0,bottom:0});
  prop(node,"onLayout",e=>{
    const size=e.bounds.size,last=viewport.peek();
    if (size.width!==last.width || size.height!==last.height) viewport.set(size);
    props.onLayout?.(e);
  });
  insert(node,body);
  insert(body,sheet);
  mountScrollbar(body,props);
  cleanup(()=>{live=false;scroll=pending=null;});
  let lastOffset=-1,lastWidth=-1,lastHeight=-1,lastTotal=-1,lastBounds;
  function update(g,y) {
    if (!g || !live) return;
    const {width,height}=g.size;
    if (!width || !height) return;
    axis[0]=g.total;axis[1]=height;axis[2]=y;
    tableAxis(axis.buffer,g.offsets.buffer);
    const from=Math.max(0,axis[7]-5);
    const to=Math.min(g.rows.length,Math.max(axis[8]+5,from+40));
    shift.set(axis[2]-axis[6]);
    if (previous!==g || from!==first || to!==end) {
      previous=g;first=from;end=to;
      visible.set(g.rows.slice(from,to));
    }
    if (lastOffset!==axis[6] || width!==lastWidth || height!==lastHeight || lastTotal!==g.total) {
      lastWidth=width;lastHeight=height;lastOffset=axis[6];lastTotal=g.total;
      props.onScroll?.({offset:{x:0,y:axis[6]},contentSize:{width,height:g.total},size:{width,height}});
    }
    if (lastBounds!==g.bounds) {
      lastBounds=g.bounds;
      if (props.onHunkBoundsChange) props.onHunkBoundsChange({hunkBounds:bounds()});
    }
    if (pending && scroll) {
      const {y,target}=pending;
      pending=null;
      if (target!=null) jump(target); else offset(y);
    }
  }
  effect(()=>{
    const g=layout();
    untracked(()=>update(g,axis[2]));
  });
  watchScroll(body,(x,y)=>{
    if (Math.abs(y-axis[2])>1 && nav!=null) {
      const target=layout()?.bounds.find(item=>item.index===nav);
      if (!target || Math.abs(y*axis[5]-Math.max(0,Math.min(target.bounds.origin.y-(props.contentInset?.top||0),axis[0]-axis[1])))>1) nav=null;
    }
    update(layout(),y);
  });
  bindProp(sheet,"style",()=>({width:viewport().width,height:Math.min(3000000,layout()?.total??0)}));

  function box(parent,style,names=[],text) {
    const view=text==null?createView():createText(text);
    const classes=names.map(name=>props.classes?.[name]).filter(Boolean).join(" ");
    if (classes) prop(view,"class",classes);
    const extra=names.map(name=>props.styles?.[name]).filter(Boolean);
    prop(view,"style",extra.length?Object.assign({},style,...extra):style);
    if (parent) insert(parent,view);
    return view;
  }
  function code(row,g,side) {
    const old=side==="old",line=row[side],tint=!row.h?"":old?"Deleted":"Added";
    const colWidth=g.width/(g.split?2:1);
    const cell=box(null,{width:colWidth,height:row.height,overflow:"hidden",flexDirection:"row",
      ...(tint && line!=null && props.background!==false && {backgroundColor:old?"#fe62621c":"#32c9711c"})},["side"]);
    if (line==null) return cell;
    const ink={fontSize:g.font,lineHeight:g.height,fontFamily:props.fontFamily??"monospace",numberOfLines:1};
    const gutter=box(cell,{width:g.gutter,height:row.height,overflow:"hidden"},["gutter"]);
    const hit=box(gutter,{width:g.gutter,height:row.height,flexDirection:"row",alignItems:"flex-start"});
    const onPress=e=>press(side,line,e),where=info(side,line);
    prop(hit,"testID","diff-line:"+side+":"+where.number);
    prop(hit,"onPress",onPress);
    if (tint && (props.indicators??"bars")==="bars") box(hit,{width:3,height:row.height,backgroundColor:old?"#dc4c4c":"#20ab56"},["indicator"+tint]);
    if (props.lineNumbers!==false) for (const name of g.split?[side]:["old","new"]) {
      const k=row[name],num=k==null?"":String(info(name,k).number);
      const t=box(hit,{...ink,width:g.number,height:g.height,textAlign:"right",marginLeft:8},
        ["lineNumber",tint && "lineNumber"+tint],num);
      if (num) prop(t,"onPress",e=>press(name,k,e));
    }
    if (props.indicators==="classic" && tint) box(hit,{...ink,width:g.cell*2,height:g.height,textAlign:"center"},
      ["indicator"+tint],old?"−":"+");
    const contentBox=box(cell,{flex:1,height:row.height,overflow:"hidden"},["content"]);
    const text=g.data[side].line(line);
    const spec=g.measure[side].lines.get(line);
    const breaks=spec?.breaks??[0];
    let ranges,style;
    if (row.link && props.inline!=="none") {
      const pair=row.link;
      ranges=pair.ranges??=new Uint32Array(diffRanges(g.data.old.line(pair.old),g.data.new.line(pair.new),
        props.inline==="char"?6:props.inline==="word"?5:4));
      const part="word"+tint;
      style={...editorStyle(props.classes?.[part]),...props.styles?.[part]};
    }
    let tab=0,run=0;
    for (let j=0;j<breaks.length;j++) {
      const start=breaks[j],stop=breaks[j+1]??text.length;
      const runs=[];
      let at=start,value="";
      const span=(end,bg,color)=>{
        if (end<=at) return;
        const s=text.slice(at,end);
        value+=spec?.tabs?s.replace(/\t/g,()=>" ".repeat(spec.tabs[tab++])):s;
        runs.push(value.length,0,0,0,0,color,bg,0);
        at=end;
      };
      while (run<ranges?.length && (ranges[run] !== (old?0:1) || ranges[run+1]<stop)) {
        if (ranges[run]===(old?0:1)) {
          span(ranges[run+1]);
          span(Math.min(stop,ranges[run+2]),style.backgroundColor??(old?"#fe626246":"#32c97146"),style.color);
          if (ranges[run+2]>stop) break;
        }
        run+=3;
      }
      const decorated=runs.length>0;
      if (decorated || spec?.tabs) span(stop);
      else value=text.slice(start,stop);
      const t=box(contentBox,{...ink,marginLeft:8,height:g.height},["line",tint && "line"+tint],value);
      if (props.selectLineOnPress) prop(t,"onPress",onPress);
      if (decorated) richText(t,value,runs,8);
    }
    cond(cell,()=>{
      const s=selected();
      return s && (!g.split || s.side===side) && row[s.side]>=s.start && row[s.side]<=s.end;
    },()=>box(null,{position:"absolute",top:0,bottom:0,left:0,right:0,pointerEvents:"none",backgroundColor:"#4488ff22"},["lineSelected"]));
    return cell;
  }
  function render(r) {
    const g=layout();
    const row=createView();
    bindProp(row,"style",()=>({position:"absolute",top:r.y+shift(),left:g.left,width:g.width,height:r.height+(r.extra||0)}));
    if (r.file) {
      const header=box(row,{height:g.height},["fileHeader"]);
      const slot=box(header,{height:g.height});
      if (props.renderFileHeader) content(slot,props.renderFileHeader({...r.file}));
      else {
        content(slot,(r.file.collapsed?"› ":"⌄ ")+r.file.path+"  +"+r.file.added+" −"+r.file.deleted);
        prop(slot,"onPress",()=>collapse(r.file.path));
      }
      return row;
    }
    if (r.separator) {
      const sep=r.separator,slot=box(row,{height:g.height},["separator"]);
      if (props.renderSeparator) content(slot,props.renderSeparator({...sep}));
      else {
        content(slot,sep.header??("⋯ "+sep.lines+" unchanged lines"));
        prop(slot,"onPress",()=>expand(sep.gap));
      }
      return row;
    }
    const line=box(row,{flexDirection:"row",height:r.height});
    for (const side of g.split?["old","new"]:[r.new==null?"old":"new"]) insert(line,code(r,g,side));
    if (r.actions && props.renderHunkActions) {
      const slot=box(row,{position:"absolute",top:0,right:0,height:g.height},["hunkActions"]);
      content(slot,props.renderHunkActions({...r.actions}));
    }
    if (r.notes) {
      let n=0;
      for (const [col,group] of r.notes.entries()) {
        if (g.split) n=0;
        for (const item of group) {
          const slot=box(row,{position:"absolute",left:g.split?col*g.width/2:0,width:g.split?g.width/2:g.width,
            top:r.height+n++*g.height,height:g.height},["annotation"]);
          content(slot,props.renderAnnotation(item));
        }
      }
    }
    if (props.renderAddAnnotation) each(row,()=>{
      const s=selected();
      return s && r[s.side]===s.end?[s]:[];
    },s=>s,s=>{
      const slot=box(null,{position:"absolute",right:0,top:r.height-g.height,height:g.height},["addAnnotation"]);
      content(slot,props.renderAddAnnotation({...s}));
      return slot;
    });
    return row;
  }
  each(sheet,visible,r=>r,r=>untracked(()=>render(r)));
  return node;
}
DiffView.stats=diffStats;
