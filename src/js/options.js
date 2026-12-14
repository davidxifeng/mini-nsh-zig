// Command, Select and Combobox share a folded index. The narrowing cache contains
// data only. Row signals and custom renderers belong to mounted cells.
import { list as optionList, observeList, bindTypeahead } from "nsh:rt";

function optionIndex(items, command) {
  let previous;
  return (items ?? []).map((entry,index) => {
    const id = command ? entry.id : entry.value;
    const title = command ? entry.label : entry.title;
    const folded = (entry.keywords?.length ? [title,...entry.keywords].join("\n") : title).toLowerCase();
    const group = entry.group;
    if (!previous || previous.name !== group) previous = {name:group, heading:{group}, line:{separator:true}};
    return {entry,id,index,title,folded,section:previous};
  });
}

function optionResults(index, readQuery, separators) {
  let last;
  return computed(() => {
    const items = index(), query = readQuery().trim().toLowerCase();
    const pool = last?.items === items && query.includes(last.query) ? last.matches : items;
    const matches = query ? pool.filter(row => row.folded.includes(query)) : items;
    last = query ? {items,query,matches} : null;
    const rows = [], enabled = [], positions = new Map();
    let section;
    const lines = separators();
    for (const row of matches) {
      if (row.section !== section) {
        if (section && lines) rows.push(row.section.line);
        section = row.section;
        if (section.name) rows.push(section.heading);
      }
      if (!row.entry.disabled) {
        positions.set(row.id,{row:rows.length, at:enabled.length});
        enabled.push(row);
      }
      rows.push(row);
    }
    return {query,rows,enabled,positions,count:matches.length};
  });
}

// One compact binding per active level. Repeating a character cycles
// through matches, while a longer prefix also considers the current item.
function bindPrefix(match, space) {
  let prefix = "", cycle = true, timer;
  function clear() {
    clearTimeout(timer);
    prefix = "";
    cycle = true;
  }
  cleanup(clear);
  bindTypeahead(c => {
    if (c === " " && !prefix) return space();
    clearTimeout(timer);
    timer = setTimeout(clear,1000);
    if (prefix && c !== prefix[0]) cycle = false;
    prefix += c;
    match(cycle ? c : prefix,cycle);
  });
  return clear;
}

function typeahead(read, choose, space) {
  bindPrefix((prefix,cycle) => {
    const {items,current} = read();
    const start = items.findIndex(row => row.id === current);
    for (let k = 0; k < items.length; k++) {
      const i = (Math.max(0,start + (cycle ? 1 : 0)) + k) % items.length;
      if (!items[i].entry.disabled && items[i].folded.startsWith(prefix)) return choose(items[i]);
    }
  },space);
}

function optionPanel(parent, props, select) {
  const command = !select;
  const searchable = () => command ? props.searchable !== false : !!props.searchable;
  const ownQuery = signal(props.defaultQuery ?? "");
  const query = select?.query ?? (() => props.query ?? ownQuery());
  const index = select?.index ?? computed(() => optionIndex(props.items,true));
  const results = optionResults(index, () => (select?.query || searchable()) && props.filterable !== false ? query() : "",
    () => command && props.separator !== false);
  const focused = signal(false);
  const mounted = new Map();
  let active = null, pointed = null, lastQuery, field, scroll, viewport = 0;
  let live = true, firstVisible = 0, endVisible = 0;
  cleanup(() => {live = false;});
  function edited(next) {
    batch(() => {
      if (props.query == null) ownQuery.set(next);
      props.onQueryChange?.({query:next});
    });
  }
  function reveal(id) {
    const pos = results().positions.get(id);
    if (!pos || !scroll) return;
    if (pos.row < firstVisible || pos.row >= endVisible)
      scroll.scrollToIndex({index:pos.row,viewPosition:pos.row < firstVisible ? 0 : 1,animated:false});
  }
  function highlight(id, follow = true) {
    if (id != null && !results().positions.has(id)) return;
    if (follow) pointed=null;
    if (active !== id) {
      mounted.get(active)?.lit.set(false);
      active = id;
      mounted.get(id)?.lit.set(true);
      if (command) props.onHighlightChange?.({highlighted:id});
    }
    if (live && follow) reveal(id);
  }
  function move(step) {
    const {enabled,positions} = results();
    if (!enabled.length) return;
    const at = positions.get(active)?.at;
    let i;
    if (step === Infinity) i = enabled.length-1;
    else if (step === -Infinity) i = 0;
    else if (at == null) i = step > 0 ? 0 : enabled.length-1;
    else if (Math.abs(step) === 1) i = (at+step+enabled.length)%enabled.length;
    else i = Math.max(0,Math.min(enabled.length-1,at+step));
    highlight(enabled[i].id);
  }
  function choose(id) {
    if (!live || !results().positions.has(id)) return;
    if (command) props.onSelect?.({id});
    else select.choose(id);
  }
  function keys() {
    const options = {when:"always",overFocused:true};
    const page = () => Math.max(1,Math.floor(viewport/32));
    keymap.bind({down:()=>move(1),up:()=>move(-1),pageup:()=>move(-page()),pagedown:()=>move(page())},
      {...options,repeat:true});
    keymap.bind({home:()=>move(-Infinity),end:()=>move(Infinity)},{when:"notEditing"});
    keymap.bind("enter",()=>choose(active),options);
    if (select) {
      const tab = ()=>select.dismiss();
      keymap.bind({tab,"shift+tab":tab},{when:"always",passThrough:true});
    }
    // Leave an unhandled Escape to a dialog surrounding the command.
    if (command) cond(parent,()=>!!(props.onCancel || (searchable() && query())),()=>{
      keymap.bind("escape",() => {
        if (searchable() && query()) edited("");
        else props.onCancel?.();
      },options);
    },null,true);
    if (!searchable() && !select?.query) {
      typeahead(()=>({items:results().enabled,current:active}),row=>highlight(row.id),()=>choose(active));
    }
  }

  function render(row) {
    const node = createView();
    if (!row.entry) {
      const part = row.separator ? "separator" : "group";
      prop(node,"__choice",row.separator ? 18 : 25);
      bindProp(node,"class",() => props[part+"Class"]);
      bindProp(node,"style",() => props[part+"Style"]);
      if (!row.separator) content(node,props.renderGroup ?
        props.renderGroup(command ? {heading:row.group} : {title:row.group}) : row.group);
      return node;
    }
    const {entry,id,title} = row;
    const cell = {lit:signal(active === id)};
    mounted.set(id,cell);
    cleanup(() => {if (mounted.get(id) === cell) mounted.delete(id);});
    const selected = () => command ? !!entry.checked : select.selected ? select.selected(id) : select.value() === id;
    bindProp(node,"__choice",() => selected() ? (command ? 24 : 23) : 22);
    prop(node,"accessibilityLabel",title);
    if (props.renderItem) bindProp(node,"__dataFlags",()=>cell.lit()?256:0);
    if (entry.disabled) prop(node,"disabled",true);
    const classes = () => project(project(project(props.itemClass,
      command ? "checked:" : "selected:",selected()),"disabled:",entry.disabled),"focus:",cell.lit());
    bindProp(node,"class",classes);
    if ("itemStyle" in props) bindProp(node,"style",()=>props.itemStyle);
    if (!entry.disabled) {
      prop(node,"onPress",()=>choose(id));
      prop(node,"__menuHover",entered=>{
        if (entered) {
          pointed=id;
          highlight(id,false);
        } else if (pointed===id) {
          pointed=null;
          if (active===id) highlight(null,false);
        }
      });
    }
    if (props.renderItem) {
      const info = {...entry,index:row.index,disabled:!!entry.disabled};
      if (command && entry.shortcut) info.shortcutLabel = keymap.label(entry.shortcut);
      content(node,props.renderItem(info));
    } else content(node,title,classes);
    return node;
  }
  function body() {
    const node = element("list");
    const measured=signal(0);
    prop(node,"ref",ref=>{scroll=ref;},true);
    prop(node,"onLayout",({bounds}) => {viewport = bounds.size.height;});
    bindProp(node,"__choice",()=>props.loading ? 27 : 21);
    if (command) bindProp(node,"accessibilityLabel",()=>props.accessibilityLabel);
    bindProp(node,"class",()=>props.listClass);
    bindProp(node,"style",()=>{
      const count=results().rows.length;
      const natural=count?(measured()||count*32):0;
      return {flexShrink:1,minHeight:0,height:Math.min(natural,count>48?288:360),...props.listStyle};
    });
    // Each option is measured once at its own cell origin. A row's
    // identity stays stable on highlight and selection changes.
    optionList(node,()=>results().rows,32,3,item=>()=>{
      const row=item();
      return row?untracked(()=>render(row)):null;
    },true);
    observeList(node,{itemVisibleThreshold:1},(first,end)=>{
      firstVisible=first;
      endVisible=end;
    });
    watchScroll(node,(_x,_y,_w,_h,_cw,ch)=>measured.set(ch));
    return node;
  }
  cond(parent,searchable,()=>{
    const holder = command ? createView() : null;
    if (holder) {
      bindProp(holder,"class",()=>props.searchBarClass);
      bindProp(holder,"style",()=>({flexDirection:"row",flexShrink:0,...props.searchBarStyle}));
      if ("searchPrefix" in props) content(holder,props.searchPrefix);
    }
    const input = Input({
      get class(){return props.searchClass;},
      get style(){return props.searchStyle;},
      get testID(){return props.searchTestID;},
      get placeholder(){return command ? props.placeholder : props.searchPlaceholder;},
      get accessibilityLabel(){return props.searchAccessibilityLabel ?? (command?props.accessibilityLabel:undefined);},
      get autoFocus(){return !command || props.autoFocus;},
      get value(){return query();},
      onFocus:()=>focused.set(true),onBlur:()=>focused.set(false),
      submitBehavior:"submit",onSubmit:()=>choose(active),onChange:e=>edited(e.value)
    });
    field = input;
    cleanup(()=>{field=undefined;});
    if (!holder) return input;
    insert(holder,input);
    if ("searchSuffix" in props) content(holder,props.searchSuffix);
    return holder;
  });
  if (command) {
    prop(parent,"onFocus",()=>focused.set(true));
    prop(parent,"onBlur",()=>focused.set(false));
  }
  cond(parent,()=>select ? select.open() : focused(),keys,null,true);
  insert(parent,body());
  if ("empty" in props) cond(parent,()=>!results().count && !props.loading,()=>props.empty);
  if (select?.query && "footer" in props) {
    const footer=part(parent,()=>props.footerClass,()=>props.footerStyle);
    placeSlot(footer,props.footer);
  }
  effect(() => {
    const state = results();
    const selected = select?.firstSelected ? select.firstSelected(state) : select?.value();
    untracked(() => {
      const first = lastQuery == null;
      const reset = lastQuery !== state.query;
      lastQuery = state.query;
      let next = !reset && state.positions.has(active) ? active : null;
      if (select && (!select.query || first) && state.positions.has(selected)) next = selected;
      if (next == null && (command || state.query || (first && select?.direction))) {
        next = state.enabled[first && select?.direction < 0 ? state.enabled.length-1 : 0]?.id ?? null;
      }
      if (first && select) select.direction = 0;
      if (reset) scroll?.scrollTo({y:0});
      highlight(next);
    });
  });
  return {
    focus:()=>{if (live) prop(field ?? parent,"__focus",true);},
    matchedCount:async()=>live ? results().count : 0,
    highlight:id=>{if (live) highlight(id);}
  };
}

function optionRef(node,target,methods) {
  if (!target) return;
  prop(node,"ref",ref=>publishRef(target,Object.assign(ref,methods)));
}

export function Command(props) {
  const node = createView();
  componentHost(node,props,["ref","accessibilityLabel"]);
  forwardClasses(node,props);
  forward(node,props,"style");
  bindProp(node,"__choice",()=>props.searchable === false ? 26 : 0);
  if ("header" in props) content(node,props.header);
  const methods = optionPanel(node,props,null);
  if ("footer" in props) content(node,props.footer);
  optionRef(node,props.ref,methods);
  return node;
}

export function Select(props) {
  const index = computed(()=>optionIndex(props.items,false));
  const own = signal(props.defaultValue ?? null);
  const value = () => props.value === undefined ? own() : props.value;
  const current = computed(()=>{
    const id=value();
    return id==null?undefined:index().find(item=>item.id===id);
  });
  const width = signal(0), focused = signal(false);
  const panel = Object.create(props,{
    popupStyle:{get:()=>({width:width()||undefined,...props.popupStyle})},
    open:{get:()=>props.disabled ? false : props.open}
  });
  const state = popupState(panel);
  const open = () => !props.disabled && state.open();
  const owner = createView();
  forwardClasses(owner,props);
  componentHost(owner,props,["testID","accessibilityLabel","accessibilityDescribedBy"]);
  forward(owner,props,"style");
  const trigger = props.trigger ?? createView();
  if (!("trigger" in props)) {
    const label = createText("");
    bindText(label,()=>current()?.title ?? props.placeholder ?? "");
    insert(trigger,label);
  }
  function change(next) {
    if (props.disabled || value() === next) return;
    if (props.value === undefined) own.set(next);
    props.onChange?.({value:next});
  }
  const select = {
    index,value,open,direction:0,dismiss:()=>state.request(false,"focus"),
    choose(id) {
      if (open()) batch(()=>{change(id); state.request(false,"select");});
    }
  };
  function toggle(direction) {
    if (props.disabled) return;
    select.direction = direction;
    state.request(!open(),"triggerPress");
  }
  forward(trigger,props,"testID");
  forward(trigger,props,"disabled");
  forward(trigger,props,"accessibilityLabel");
  forward(trigger,props,"accessibilityDescribedBy");
  bindProp(trigger,"__choice",()=>open() ? 20 : 19);
  bindProp(trigger,"__choiceValue",()=>current()?.title ?? props.placeholder ?? "");
  prop(trigger,"onLayout",e=>width.set(e.bounds.size.width));
  prop(trigger,"onFocus",()=>focused.set(true));
  prop(trigger,"onBlur",()=>focused.set(false));
  prop(trigger,"onPress",()=>toggle(0));
  insert(owner,trigger);
  cond(owner,()=>focused() && !props.disabled && !open(),()=>{
    const first = ()=>toggle(1);
    keymap.bind({down:first,up:()=>toggle(-1),enter:first},{overFocused:true});
    typeahead(()=>({items:index(),current:value()}),row=>change(row.id),first);
  },null,true);
  optionClear(owner,props,()=>value()!=null,()=>change(null));
  return mountAnchored(owner,trigger,panel,{...state,open},false,select);
}

function optionClear(owner,props,visible,clearValue) {
  if ("cleanable" in props) cond(owner,()=>props.cleanable && visible(),()=>{
    const clear = createView();
    prop(clear,"role","button");
    prop(clear,"focusable",false);
    bindProp(clear,"class",()=>props.clearButtonClass);
    bindProp(clear,"style",()=>props.clearButtonStyle);
    bindProp(clear,"accessibilityLabel",()=>props.clearButtonAccessibilityLabel ?? "Clear");
    forward(clear,props,"disabled");
    prop(clear,"onPress",()=>{if (!props.disabled) clearValue();});
    content(clear,props.clearButton ?? "×");
    return clear;
  });
}

// Combobox keeps its input in the anchor. Only the list and footer are
// mounted per opening. The choice order can differ from the item order.
export function Combobox(props) {
  const owner=createView();
  forwardClasses(owner,props);
  componentHost(owner,props,["ref","accessibilityLabel","accessibilityDescribedBy","onLayout"]);
  bindProp(owner,"style",()=>({flexDirection:"row",...flattenStyle(props.style)}));
  const index=computed(()=>optionIndex(props.items,false));
  const own=signal(props.defaultValue??[]);
  const current=computed(()=>props.value??own());
  // The common single-selection path needs no secondary index.
  const lookup=computed(()=>{
    const map=new Map();
    for (const row of index()) if (!map.has(row.id)) map.set(row.id,row.title);
    return map;
  });
  const titles=computed(()=>{
    const values=current();
    if (!values.length) return [];
    if (values.length===1) {
      const row=index().find(r=>r.id===values[0]);
      return row?[row.title]:[];
    }
    const map=lookup();
    return values.filter(v=>map.has(v)).map(v=>map.get(v));
  });
  const selectedSet=computed(()=>current().length>1?new Set(current()):null);
  const selected=id=>selectedSet()?.has(id)??current()[0]===id;
  const width=signal(0), focused=signal(false), typed=signal(false);
  const ownQuery=signal(props.defaultQuery??"");
  const query=()=>props.query??ownQuery();
  const panel=Object.create(props,{
    popupStyle:{get:()=>({width:width()||undefined,...props.popupStyle})},
    open:{get:()=>props.disabled?false:props.open},
    searchable:{value:false},cover:{value:false}
  });
  const state=popupState(panel);
  const open=()=>!props.disabled && state.open();
  let live=true, wasOpen=false, field, pending, replaced;
  cleanup(()=>{live=false;field=null;});
  const focus=()=>{if (live && !props.disabled && !focused()) field?.focus();};
  optionRef(owner,props.ref,{focus});
  prop(owner,"onLayout",e=>{ width.set(e.bounds.size.width); props.onLayout?.(e); });
  function change(next) {
    const values=current();
    if (values.length===next.length && values.every((v,i)=>v===next[i])) return;
    if (props.value==null) own.set(next);
    props.onChange?.({value:next.slice()});
  }
  const select={
    open,index,selected,query,value:()=>current()[0],direction:0,
    firstSelected(state) {
      const values=current();
      if (values.length<2) return values[0];
      const set=selectedSet();
      return state.enabled.find(row=>set.has(row.id))?.id;
    },
    dismiss:()=>state.request(false,"focus"),
    choose(id) {
      if (!open()) return;
      batch(()=>{
        if (props.multiple) {
          const next=current().slice(), at=next.indexOf(id);
          if (at<0) next.push(id); else next.splice(at,1);
          change(next);
        } else {
          change([id]);
          state.request(false,"select");
        }
      });
    }
  };
  function toggle(direction=0) {
    if (props.disabled) return;
    select.direction=direction;
    state.request(!open(),"triggerPress");
  }
  effect(()=>{
    const visible=open();
    if (visible===wasOpen) return;
    wasOpen=visible;
    untracked(()=>{
      if (!visible) {
        replaced=pending=undefined;
        typed.set(false);
        ownQuery.set(props.defaultQuery??"");
        props.onConfirm?.({value:current().slice()});
      } else if (pending!==undefined) {
        typed.set(true);
        ownQuery.set(pending);
        pending=undefined;
      }
    });
  });
  effect(()=>{
    if (!props.disabled) return;
    state.reset();
    pending=replaced=undefined;
    focused.set(false);
  });
  function edit(text) {
    if (props.disabled) return;
    const title=props.multiple?"":typed()?replaced:titles()[0];
    if (title && text.length>title.length && text.startsWith(title)) {
      text=text.slice(title.length);
      replaced=title;
    } else replaced=undefined;
    batch(()=>{
      if (!open()) {
        pending=text;
        select.direction=0;
        state.request(true,"inputChange");
      } else {
        typed.set(true);
        ownQuery.set(text);
      }
      props.onQueryChange?.({query:text});
    });
  }
  if ("prefix" in props) placeSlot(owner,props.prefix);
  const input=Input({
    get testID(){return props.inputTestID;},
    get disabled(){return props.disabled;},
    get readonly(){return props.disabled;},
    get placeholder(){return props.placeholder;},
    get autoFocus(){return props.autoFocus;},
    get style(){return props.inputStyle;},
    get class(){return props.inputClass;},
    get value(){return typed()||props.multiple?query():titles()[0]??"";},
    role:"combobox",autoCorrect:false,submitBehavior:"submit",
    get accessibilityLabel(){return props.accessibilityLabel;},
    get accessibilityDescribedBy(){return props.accessibilityDescribedBy;},
    get accessibilityState(){return {expanded:open(),hasPopup:true};},
    get accessibilityValue(){return titles().length?{text:titles().join(", ")}:null;},
    ref:ref=>{field=ref;},
    onChange:e=>edit(e.value),
    onFocus:()=>{
      focused.set(true);
      if (!props.multiple && !typed() && titles()[0]) field?.setSelection(0,titles()[0].length);
    },
    onBlur:()=>focused.set(false)
  });
  prop(input,"onPress",()=>{if (!open()||!typed()) toggle();});
  insert(owner,input);
  optionClear(owner,props,()=>current().length>0,()=>{change([]);focus();});
  if ("triggerButton" in props) {
    const trigger=props.triggerButton;
    if (trigger) {
      prop(trigger,"role","button");
      prop(trigger,"focusable",false);
      prop(trigger,"accessibilityElementsHidden",true);
      forward(trigger,props,"disabled");
      prop(trigger,"onPress",()=>toggle());
      insert(owner,trigger);
    }
  }
  if ("suffix" in props) placeSlot(owner,props.suffix);
  const keys={when:"always",overFocused:true};
  cond(owner,()=>focused()&&!open()&&!props.disabled,()=>{
    keymap.bind({down:()=>toggle(1),up:()=>toggle(-1)},keys);
  },null,true);
  cond(owner,open,()=>{keymap.bind("mod+enter",()=>state.request(false,"select"),keys);},null,true);
  return mountAnchored(owner,owner,panel,{...state,open},false,select);
}
