// Command and Select share a folded index. The narrowing cache contains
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
  const query = () => props.query ?? ownQuery();
  const index = select?.index ?? computed(() => optionIndex(props.items,true));
  const results = optionResults(index, () => searchable() && props.filterable !== false ? query() : "",
    () => command && props.separator !== false);
  const focused = signal(false);
  const mounted = new Map();
  let active = null, lastQuery, field, scroll, viewport = 0, offset = 0;
  let virtual = false, live = true, firstVisible = 0, endVisible = 0;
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
    if (virtual) {
      if (pos.row < firstVisible || pos.row >= endVisible)
        scroll.scrollToIndex({index:pos.row,viewPosition:pos.row < firstVisible ? 0 : 1,animated:false});
      return;
    }
    const cell = mounted.get(id);
    if (cell && cell.bounds && viewport) {
      const top = cell.bounds.origin.y, bottom = top + cell.bounds.size.height;
      if (top < offset) scroll.scrollTo({y:top});
      else if (bottom > offset + viewport) scroll.scrollTo({y:bottom - viewport});
    }
  }
  function highlight(id, follow = true) {
    if (id != null && !results().positions.has(id)) return;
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
    if (!searchable()) {
      typeahead(()=>({items:results().enabled,current:active}),row=>highlight(row.id),()=>choose(active));
    }
  }

  function render(row, slot) {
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
    const selected = () => command ? !!entry.checked : select.value() === id;
    bindProp(node,"__choice",() => selected() ? (command ? 24 : 23) : 22);
    prop(node,"accessibilityLabel",title);
    if (props.renderItem) bindProp(node,"__dataFlags",()=>cell.lit()?256:0);
    if (entry.disabled) prop(node,"disabled",true);
    const classes = () => project(project(project(props.itemClass,
      command ? "checked:" : "selected:",selected()),"disabled:",entry.disabled),"focus:",cell.lit());
    bindProp(node,"class",classes);
    if ("itemStyle" in props) bindProp(node,"style",()=>props.itemStyle);
    if (!virtual) prop(slot,"onLayout",({bounds}) => {
      cell.bounds = bounds;
      if (id === active) reveal(id);
    });
    if (!entry.disabled) {
      prop(node,"onPress",()=>choose(id));
      prop(node,"__menuHover",()=>highlight(id,false));
    }
    if (props.renderItem) {
      const info = {...entry,index:row.index,disabled:!!entry.disabled};
      if (command && entry.shortcut) info.shortcutLabel = keymap.label(entry.shortcut);
      content(node,props.renderItem(info));
    } else content(node,title,classes);
    return node;
  }
  function body(large) {
    virtual = large;
    firstVisible = endVisible = offset = viewport = 0;
    const node = element(large ? "list" : "scroll");
    prop(node,"ref",ref=>{scroll=ref;},large ? true : "scroll");
    prop(node,"onLayout",({bounds}) => {viewport = bounds.size.height; if (!large) reveal(active);});
    prop(node,"onScroll",e=>{offset=e.offset.y;});
    bindProp(node,"__choice",()=>props.loading ? 27 : 21);
    if (command) bindProp(node,"accessibilityLabel",()=>props.accessibilityLabel);
    bindProp(node,"class",()=>props.listClass);
    bindProp(node,"style",()=>({flexShrink:1,minHeight:0,...(large ? {height:288} : {maxHeight:360}),...props.listStyle}));
    if (large) {
      optionList(node,()=>results().rows,32,3,item=>{
        const slot = createView();
        each(slot,()=>[item()],row=>row,render);
        return slot;
      },true);
      observeList(node,{itemVisibleThreshold:1},(first,end)=>{
        firstVisible = first;
        endVisible = end;
      });
    } else each(node,()=>{
      // A dependent effect may run before the virtual branch replaces this one.
      const rows = results().rows;
      return rows.length > 48 ? [] : rows;
    },row=>row,row=>{
      // Match List's local row coordinates. The wrapper owns the
      // scroll-relative position and includes the row's margins.
      const slot=createView();
      insert(slot,render(row,slot));
      return slot;
    });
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
  // Small menus shrink to the measured content. Long lists use the Core
  // recycler so a large command catalog never builds all of its views.
  cond(parent,()=>results().rows.length > 48,()=>body(true),()=>body(false));
  if ("empty" in props) cond(parent,()=>!results().count && !props.loading,()=>props.empty);
  effect(() => {
    const state = results();
    const selected = select?.value();
    untracked(() => {
      const first = lastQuery == null;
      const reset = lastQuery !== state.query;
      lastQuery = state.query;
      let next = !reset && state.positions.has(active) ? active : null;
      if (select && state.positions.has(selected)) next = selected;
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

export function Command(props) {
  const node = createView();
  for (const k of ["testID","style","class","className"]) forward(node,props,k);
  bindProp(node,"__choice",()=>props.searchable === false ? 26 : 0);
  if ("header" in props) content(node,props.header);
  const methods = optionPanel(node,props,null);
  if ("footer" in props) content(node,props.footer);
  if (props.ref) {
    const target = props.ref;
    let published;
    prop(node,"ref",ref=>{
      if (ref) published = Object.assign(ref,methods);
      if (target.set) {
        if (ref || target.peek() === published) target.set(ref ?? null);
      } else target(ref);
    });
  }
  return node;
}

export function Select(props) {
  const index = computed(()=>optionIndex(props.items,false));
  const own = signal(props.defaultValue ?? null);
  const value = () => props.value === undefined ? own() : props.value;
  const current = computed(()=>index().find(item=>item.id === value()));
  const width = signal(0), focused = signal(false);
  const panel = Object.create(props,{
    popupStyle:{get:()=>({width:width()||undefined,...props.popupStyle})},
    open:{get:()=>props.disabled ? false : props.open}
  });
  const state = popupState(panel);
  const open = () => !props.disabled && state.open();
  const owner = createView();
  forwardClasses(owner,props);
  for (const key of ["style","ref"]) forward(owner,props,key);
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
  if ("cleanable" in props) cond(owner,()=>props.cleanable && value()!=null,()=>{
    const clear = createView();
    prop(clear,"role","button");
    prop(clear,"focusable",false);
    bindProp(clear,"class",()=>props.clearButtonClass);
    bindProp(clear,"style",()=>props.clearButtonStyle);
    bindProp(clear,"accessibilityLabel",()=>props.clearButtonAccessibilityLabel ?? "Clear");
    forward(clear,props,"disabled");
    prop(clear,"onPress",()=>change(null));
    content(clear,props.clearButton ?? "×");
    return clear;
  });
  return mountAnchored(owner,trigger,panel,{...state,open},false,select);
}
