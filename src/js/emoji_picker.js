import { screenReaderEnabled } from "nsh";
import { emojiCount, emojiFind, emojiRecord, emojiRank, emojiCollect } from "nsh:rt";

const emojiGroups = ["recent","smileysEmotion","peopleBody","animalsNature","foodDrink",
  "travelPlaces","activities","objects","symbols","flags"];
const emojiTones = {light:"🏻",mediumLight:"🏼",medium:"🏽",mediumDark:"🏾",dark:"🏿"};
const allVersions = 0xffffffff;

function emojiVersion(value) {
  const match = /^(\d+)(?:\.(\d+))?$/.exec(value?.trim()??"");
  if (!match || Number(match[1])>65535 || Number(match[2])>65535) return allVersions;
  return Number(match[1])*65536+Number(match[2]??0);
}

function emojiAnnotations(values) {
  const index = new Map();
  for (const a of values??[]) {
    const id = emojiFind(a.emoji,allVersions);
    if (id<0) continue;
    const words = a.keywords??[];
    index.set(id,{label:a.label,words,name:a.label.toLowerCase(),tags:words.join("\n").toLowerCase()});
  }
  return index;
}

function annotationRank(text,q,hit) {
  let rank = 3;
  for (let i=text.indexOf(q);i>=0;i=text.indexOf(q,i+q.length)) {
    if (!i || !/[\p{L}\p{N}]$/u.test(text.slice(0,i))) return hit;
    rank = 2;
  }
  return rank;
}

// Glyphs, names and keywords cross into JS only for a mounted cell, an
// event, or a ref lookup. The grid itself holds compact catalogue indices.
function emojiEntry(id,tone,annotations) {
  const raw = emojiRecord(id);
  if (!raw) return null;
  const [base,g,version,light,name,...keywords] = raw.split("\t");
  const app = annotations.get(id), modifier = emojiTones[tone];
  const emoji = light && modifier ? light.replaceAll("🏻",modifier) : base;
  const group = emojiGroups[+g<2 ? +g+1 : +g];
  return {base,emoji,label:app?.label??name,keywords:app?keywords.concat(app.words):keywords,
    version,group,hasSkinTones:!!light};
}

function emojiGrid(props,query,annotations) {
  const size = emojiCount(), result = new Uint16Array(size);
  let ranks, previous, priorQuery, priorIndex;
  return computed(()=>{
    const q = query(), index = annotations(), tone = props.skinTone??"none";
    const groups = props.groups??emojiGroups, labels = props.groupLabels??{};
    const max = emojiVersion(props.emojiVersion), columns = Math.min(size,Math.max(1,Math.trunc(props.columns??8)||1));
    const rows = [], cells = [], sections = new Map(), rowOf = [];
    const same = previous && previous.tone===tone && previous.columns===columns && previous.index===index;
    function section(group,items,header) {
      if (!items.length) return;
      if (!sections.has(group)) sections.set(group,rows.length);
      if (header) rows.push({header:true,group,first:items[0]&4095,label:labels[group]??"",tone,index});
      for (let i=0;i<items.length;i+=columns) {
        const start = cells.length, len = Math.min(columns,items.length-i);
        const last = same && previous.rows[rows.length];
        let reuse = last && last.start===start && last.group===group && last.len===len;
        for (let j=0;j<len;j++) {
          const id = items[i+j]&4095;
          if (reuse && id!==last.ids[j]) reuse=false;
          rowOf.push(rows.length);
          cells.push(id);
        }
        rows.push(reuse?last:{start,len,group,ids:cells.slice(start),tone,index,columns});
      }
    }
    if (q) {
      ranks ??= new Uint8Array(size);
      const narrow = priorIndex===index && !!priorQuery && q.includes(priorQuery);
      emojiRank(q,ranks.buffer,narrow);
      for (const [id,a] of index) {
        if (ranks[id]===0) continue;
        ranks[id] = Math.min(ranks[id],annotationRank(a.name,q,0),annotationRank(a.tags,q,1));
      }
      let mask = 0;
      for (const group of groups) {
        const g = emojiGroups.indexOf(group);
        if (g>0) mask |= 1<<g;
      }
      const n = emojiCollect(ranks.buffer,mask,max,result.buffer);
      if (n) section(emojiGroups[result[0]>>12],result.subarray(0,n),false);
    } else {
      for (const group of groups) {
        const g = emojiGroups.indexOf(group);
        if (g<0) continue;
        const header = props.renderGroup!=null || labels[group]!=null;
        if (!g) {
          const recent = new Set();
          for (const text of props.recent??[]) {
            const id = emojiFind(text,max);
            if (id>=0) recent.add(id);
          }
          section(group,Array.from(recent),header);
        } else {
          const n = emojiCollect(null,1<<g,max,result.buffer);
          section(group,result.subarray(0,n),header);
        }
      }
    }
    priorQuery = q;
    priorIndex = index;
    return previous = {rows,cells,rowOf,sections,q,tone,index,columns};
  });
}

export function EmojiPicker(props) {
  const node = createView(), list = element("list");
  const own = signal(props.defaultQuery??""), fieldFocus = signal(false), rootFocus = signal(false);
  const searchable = ()=>props.searchable!==false;
  const value = ()=>props.query??own();
  const query = computed(()=>searchable()?value().trim().toLowerCase():"");
  const index = computed(()=>emojiAnnotations(props.annotations));
  const grid = emojiGrid(props,query,index);
  const mounted = new Map();
  let live=true, field, scroll, active, selected, lastQuery, reported, pointer;
  let first=0,end=0,pending;
  cleanup(()=>{live=false;});
  function entry(id) {return id==null?null:emojiEntry(id,props.skinTone,index());}
  function edited(text) {
    if (props.query==null) own.set(text);
    props.onQueryChange?.({query:text});
  }
  function report(group) {
    if (!group || reported===group) return;
    reported=group;
    props.onGroupChange?.({group});
  }
  function reveal(row) {
    if (!scroll || end<=first) {pending=row;return;}
    pending=undefined;
    if (row>=first && row<end) return;
    const before = row<first;
    if (before && grid().rows[row-1]?.header) --row;
    scroll.scrollToIndex({index:row,viewPosition:before?0:1,animated:false});
  }
  function highlight(at,keyboard) {
    const state=grid(), id=state.cells[at];
    if (active!==at) {
      mounted.get(active)?.set(false);
      active=at;
      mounted.get(active)?.set(true);
    }
    if (selected!==id) {
      selected=id;
      const highlighted=entry(id);
      if (keyboard && highlighted && screenReaderEnabled()) announce(highlighted.label);
      props.onHighlightChange?.({highlighted});
    }
    if (keyboard && live && id!=null) reveal(state.rowOf[at]);
  }
  function choose(at) {
    const current = entry(grid().cells[at]);
    if (current) props.onSelect?.({emoji:current.emoji,base:current.base,skinTone:props.skinTone??"none",label:current.label});
  }
  function accept(){choose(active);}
  function move(direction,steps) {
    const {rows,rowOf,cells}=grid();
    if (!cells.length) return;
    let at = active;
    if (at==null || direction===0) at = steps===Infinity?cells.length-1:0;
    else if (!steps) at = Math.min(cells.length-1,Math.max(0,at+direction));
    else {
      let r=rowOf[at];
      const column=at-rows[r].start;
      while (steps>0) {
        const row=rows[r+=direction];
        if (!row) break;
        if (!row.header) {
          at=row.start+Math.min(column,row.len-1);
          --steps;
        }
      }
    }
    highlight(at,true);
  }
  const rtl=signal(false);
  prop(node,"onLayout",()=>rtl.set(layoutRtl(node)));
  const focused=()=>searchable()?fieldFocus():rootFocus();
  cond(node,focused,()=>{
    const options={when:searchable()?"always":"notEditing",overFocused:true};
    const page=()=>Math.max(1,end-first||6);
    keymap.bind({up:()=>move(-1,1),down:()=>move(1,1),pageup:()=>move(-1,page()),pagedown:()=>move(1,page())},
      {...options,repeat:true});
    cond(node,()=>!query(),()=>{
      keymap.bind({left:()=>move(rtl()?1:-1),right:()=>move(rtl()?-1:1)},{...options,repeat:true});
    },null,true);
    keymap.bind({home:()=>move(0,0),end:()=>move(0,Infinity)},{when:"notEditing",repeat:true,overFocused:true});
    keymap.bind("enter",accept,options);
    if (!searchable()) keymap.bind("space",accept,options);
    keymap.bind("escape",()=>{
      if (searchable() && value()) edited("");
      else props.onCancel?.();
    },{when:"always",overFocused:true});
  },null,true);

  forwardClasses(node,props);
  forward(node,props,"style");
  forward(node,props,"testID");
  bindProp(node,"focusable",()=>!searchable());
  prop(node,"onFocus",()=>rootFocus.set(true));
  prop(node,"onBlur",()=>rootFocus.set(false));
  if ("header" in props) content(node,props.header);
  cond(node,searchable,()=>{
    const bar=createView();
    bindProp(bar,"class",()=>props.searchBarClass);
    bindProp(bar,"style",()=>props.searchBarStyle);
    if ("searchPrefix" in props) content(bar,props.searchPrefix);
    field=Input({
      get class(){return props.searchClass;},get style(){return props.searchStyle;},
      get accessibilityLabel(){return props.searchAccessibilityLabel??props.accessibilityLabel;},
      get placeholder(){return props.placeholder??"";},get autoFocus(){return props.autoFocus;},
      get value(){return value();},submitBehavior:"submit",
      onFocus:()=>fieldFocus.set(true),onBlur:()=>fieldFocus.set(false),
      onSubmit:accept,onChange:e=>edited(e.value),
    });
    cleanup(()=>{field=undefined;fieldFocus.set(false);});
    insert(bar,field);
    if ("searchSuffix" in props) content(bar,props.searchSuffix);
    return bar;
  });

  function render(row) {
    const box=createView();
    if (row.header) {
      prop(box,"__choice",25);
      bindProp(box,"class",()=>props.groupClass);
      bindProp(box,"style",()=>props.groupStyle);
      const first=emojiEntry(row.first,row.tone,row.index).emoji;
      content(box,props.renderGroup?props.renderGroup({id:row.group,label:row.label,first}):row.label,()=>props.groupClass??"");
      return box;
    }
    bindProp(box,"class",()=>"flex-row "+(props.rowClass??""));
    if ("rowStyle" in props) bindProp(box,"style",()=>props.rowStyle);
    for (let i=0;i<row.columns;i++) {
      const cell=createView();
      insert(box,cell);
      prop(cell,"__choice",22);
      prop(cell,"focusable",false);
      if (i>=row.len) {
        prop(cell,"accessibilityElementsHidden",true);
        bindProp(cell,"class",()=>props.itemClass);
        bindProp(cell,"style",()=>({...flattenStyle(props.itemStyle),visibility:"hidden"}));
        continue;
      }
      const at=row.start+i, data=emojiEntry(row.ids[i],row.tone,row.index);
      const lit=signal(active===at);
      mounted.set(at,lit);
      cleanup(()=>{if (mounted.get(at)===lit) mounted.delete(at);});
      prop(cell,"accessibilityLabel",data.label);
      bindProp(cell,"__dataFlags",()=>lit()?256:0);
      const classes=()=>project(props.itemClass,"focus:",lit());
      if ("itemClass" in props) bindProp(cell,"class",classes);
      if ("itemStyle" in props) bindProp(cell,"style",()=>props.itemStyle);
      let down=false;
      prop(cell,"onMouseMove",e=>{
        const pt=e.pagePosition;
        if (e.pressedButton || pointer && pointer.x===pt.x && pointer.y===pt.y) return;
        pointer=pt;
        highlight(at,false);
      });
      prop(cell,"onPressDown",()=>{down=true;choose(at);});
      prop(cell,"onPress",()=>{if (!down) choose(at);down=false;});
      content(cell,props.renderItem?props.renderItem(data):data.emoji,classes);
    }
    return box;
  }
  prop(list,"ref",v=>{scroll=v;},true);
  prop(list,"__choice",21);
  forward(list,props,"accessibilityLabel");
  bindProp(list,"class",()=>props.listClass);
  bindProp(list,"style",()=>({flexGrow:1,flexShrink:1,minHeight:0,...flattenStyle(props.listStyle)}));
  optionList(list,()=>grid().rows,40,3,item=>()=>{
    const row=item();
    return row?untracked(()=>render(row)):null;
  },true);
  observeList(list,{itemVisibleThreshold:0.995},(a,b)=>{
    first=a; end=b;
    if (b<=a) return;
    if (pending!=null) reveal(pending);
    if (!query()) report(grid().rows[a]?.group);
  });
  insert(node,list);
  if ("empty" in props) cond(node,()=>!grid().cells.length,()=>props.empty);
  if ("footer" in props) content(node,props.footer);
  effect(()=>{
    const state=grid();
    untracked(()=>{
      const reset=lastQuery!==state.q;
      const initial=lastQuery==null;
      lastQuery=state.q;
      if (state.q) reported=undefined;
      if (reset) pending=undefined;
      const kept=reset || selected==null ? -1 : state.cells.indexOf(selected);
      const next=kept>=0 ? kept : state.q && state.cells.length ? 0 : undefined;
      highlight(next,!initial && reset && next!=null);
      if (!state.q && end>first) report(state.rows[first]?.group);
    });
  });
  optionRef(node,props.ref,{
    focus(){if (live) prop(field??node,"__focus",true);},
    highlight(text) {
      if (!live) return;
      const at=grid().cells.indexOf(emojiFind(text,allVersions));
      if (at>=0) highlight(at,true);
    },
    scrollToGroup(group,animated=true) {
      if (!live) return;
      const row=grid().sections.get(group);
      if (row==null) return;
      scroll?.scrollToIndex({index:row,viewPosition:0,animated});
      if (!query()) report(group);
    },
    entry(text) {
      const id=live?emojiFind(text,allVersions):-1;
      return Promise.resolve(id<0?null:entry(id));
    },
    matchedCount(){return Promise.resolve(live?grid().cells.length:0);}
  });
  return node;
}
