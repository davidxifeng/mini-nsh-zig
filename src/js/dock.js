// Center tree geometry is independent of panel ownership. Like NSH, keep the
// panels in one keyed collection so moving a tab never disposes its contents.
function dockFrames(node, rect, frames, handles, resize) {
  if (node.type === "tabs") {
    frames.set(node.id,rect);
    return;
  }
  const row = node.axis === "horizontal";
  const along = row ? "width" : "height", origin = row ? "left" : "top";
  let fixed = 0, flexible = 0;
  const lengths = node.children.map((_,i) => {
    const size = resize?.id === node.id ? resize.sizes[i] : node.sizes?.[i];
    if (size == null) { flexible++; return null; }
    fixed += Math.max(0,size);
    return Math.max(0,size);
  });
  const space = rect[along];
  const scale = fixed && (!flexible || fixed > space) ? space/fixed : 1;
  let offset = rect[origin];
  node.children.forEach((child,i) => {
    const length = lengths[i] == null ? Math.max(0,space-fixed)/flexible : lengths[i]*scale;
    lengths[i] = length;
    dockFrames(child,{...rect,[origin]:offset,[along]:length},frames,handles,resize);
    offset += length;
    if (i+1 < node.children.length)
      handles.push({id:node.id,index:i,axis:node.axis,lengths,space,rect:{...rect,[origin]:offset-4.5,[along]:9}});
  });
}

export function DockArea(props) {
  let nextId = 1;
  const empty = () => ({type:"split",axis:"horizontal",children:[]});
  const local = signal(props.defaultLayout ?? {center:empty()});
  const zoom = signal(null), size = signal(null), pointer = signal(null), drop = signal(null);
  const ids = new WeakMap(), edges = ["left","right","bottom"];
  const presented = signal(null);
  const model = computed(() => {
    const layout = props.layout ?? local(), groups = [], panels = new Map();
    function scan(node) {
      if (node.id != null) nextId = Math.max(nextId,node.id+1);
      if (node.type === "split") node.children.forEach(scan);
    }
    const placements = new Map();
    function visit(item,where) {
      let id = item.id ?? ids.get(item);
      if (id == null || placements.has(id)) {
        id = ids.get(item);
        if (id == null || placements.has(id)) ids.set(item,id = nextId++);
      }
      placements.set(id,where);
      if (item.type === "split") {
        const children = item.children.map(child => visit(child,where));
        const sizes = children.map((_,index) => {
          const size = item.sizes?.[index];
          return Number.isFinite(size) && size > 0 ? size : null;
        });
        return {...item,id,children,sizes};
      }
      const group = {...item,id,panels:[]};
      groups.push(group);
      for (const key of item.panels) {
        if (panels.has(key)) continue;
        panels.set(key,group);
        group.panels.push(key);
      }
      group.activeIndex = Math.max(0,Math.min(group.panels.length-1,item.activeIndex ?? 0));
      return group;
    }
    scan(layout.center);
    for (const side of edges) if (layout[side]) scan(layout[side].layout);
    const next = {...layout,center:visit(layout.center,"center")};
    for (const side of edges) {
      const dock = layout[side];
      if (dock) next[side] = {...dock,layout:visit(dock.layout,side),
        size:Number.isFinite(dock.size) ? Math.max(100,dock.size) : 200,
        open:dock.open !== false,collapsible:dock.collapsible !== false};
    }
    return {layout:next,groups,panels,placements};
  });
  const focus = signal(null);
  const compact = () => props.compact ?? ((size() ?? windowSize()).width < 600);
  const areaOf = id => model().placements.get(id);
  const centers = computed(() => model().groups.filter(g => areaOf(g.id) === "center"));
  const isOpen = side => !!model().layout[side] && (compact() ? presented() === side : model().layout[side].open);
  const reported = new Map();
  effect(() => {
    if (presented() && (!compact() || !model().layout[presented()])) presented.set(null);
    for (const placement of edges) {
      const dock = model().layout[placement];
      if (!dock) { reported.delete(placement); continue; }
      const open = isOpen(placement), old = reported.get(placement) ?? dock.open;
      reported.set(placement,open);
      if (open !== old) untracked(() => props.onDockOpenChange?.({placement,open}));
    }
  });
  const single = computed(() => {
    const groups = centers(), focused = zoom();
    if (groups.some(g => g.id === focused)) return focused;
    if (compact())
      return groups.find(g => g.id === focus())?.id ?? groups[0]?.id;
  });
  const resizing = signal(null);
  const geometry = computed(() => {
    const handles = [], frames = new Map(), regions = new Map();
    const layout = model().layout, {width,height} = size() ?? windowSize();
    const narrow = compact(), current = single();
    const outer = {left:0,top:0,width,height};
    const center = {...outer};
    for (const side of edges) {
      if (!isOpen(side) || (!narrow && current != null)) continue;
      const dock = layout[side], base = narrow ? outer : center;
      const horizontal = side !== "bottom", dim = horizontal ? "width" : "height";
      const length = Math.min(base[dim],dock.size);
      const rect = {...base,[dim]:length};
      if (side === "right") rect.left += base.width-length;
      if (side === "bottom") rect.top += base.height-length;
      if (!narrow) {
        center[dim] -= length;
        if (side === "left") center.left += length;
      }
      regions.set(side,rect);
      dockFrames(dock.layout,{...rect,left:0,top:0},frames,handles,resizing());
    }
    regions.set("center",{left:0,top:0});
    if (current != null) frames.set(current,center);
    else dockFrames(layout.center,center,frames,handles,resizing());
    return {frames,handles,regions};
  });
  const frames = () => geometry().frames;
  const selected = g => g.panels[g.activeIndex];
  let active = new Set();
  effect(() => {
    const shown = new Set();
    for (const group of model().groups)
      if (frames().has(group.id) && selected(group) != null) shown.add(selected(group));
    untracked(() => {
      for (const panel of active) if (!shown.has(panel)) props.onPanelActiveChange?.({panel,active:false});
      for (const panel of shown) if (!active.has(panel)) props.onPanelActiveChange?.({panel,active:true});
      active = shown;
    });
  });

  function edit(transform,resize) {
    const {layout} = model();
    function walk(node) {
      if (node.type === "tabs") return transform(node);
      if (resize?.id === node.id) return {...node,sizes:resize.sizes};
      const children = [], sizes = [];
      node.children.forEach((child,i) => {
        const next = walk(child);
        if (next) { children.push(next); sizes.push(node.sizes?.[i] ?? null); }
      });
      return children.length ? {...node,children,sizes} : null;
    }
    const next = {...layout,center:walk(layout.center) ?? empty()};
    for (const side of edges) if (layout[side]) {
      const root = walk(layout[side].layout);
      if (root) next[side] = {...layout[side],layout:root};
      else delete next[side];
    }
    publish(next);
  }
  function publish(next) {
    if (props.layout == null) local.set(next);
    props.onLayoutChange?.({layout:next});
  }
  function patchDock(side,patch) {
    const layout = model().layout;
    if (edges.includes(side) && layout[side])
      publish({...layout,[side]:{...layout[side],...patch}});
  }
  function setDockOpen(side,open) {
    const dock = model().layout[side];
    if (!edges.includes(side) || !dock || isOpen(side) === open) return;
    if (compact()) presented.set(open ? side : null);
    else if (open || dock.collapsible) patchDock(side,{open});
  }
  function selectPanel(panel) {
    const target = model().panels.get(panel);
    if (!target) return;
    const where = areaOf(target.id);
    if (where === "center") focus.set(target.id);
    else if (!isOpen(where)) setDockOpen(where,true);
    if (selected(target) !== panel)
      edit(g => g.id === target.id ? {...g,activeIndex:g.panels.indexOf(panel)} : g);
  }
  function move(panel,target,side) {
    const source = model().panels.get(panel);
    if (!source || props.locked) return;
    if (target === source.id && !side) return selectPanel(panel);
    if (target != null && !model().groups.some(g => g.id === target)) return;
    if (target === source.id && source.panels.length === 1) return;
    edit(group => {
      if (group === source) {
        const panels = group.panels.filter(key => key !== panel);
        if (!panels.length) return null;
        const kept = panels.indexOf(selected(group));
        group = {...group,panels,activeIndex:kept < 0 ? Math.min(group.activeIndex,panels.length-1) : kept};
      }
      if (group.id !== target) return group;
      if (!side) return {...group,panels:group.panels.concat(panel),activeIndex:group.panels.length};
      const added = {type:"tabs",panels:[panel],id:nextId++};
      return {type:"split",axis:side === "left" || side === "right" ? "horizontal" : "vertical",
        children:side === "left" || side === "top" ? [added,group] : [group,added]};
    });
    if (target == null) props.onPanelRemove?.({panel});
  }
  const api = {
    async groupOf(key) { return model().panels.get(key)?.id ?? null; },
    async layout() { return model().layout; },
    async zoomedGroup() { return zoom(); },
    selectPanel,
    setDockOpen,
    toggleDock(side) { setDockOpen(side,!isOpen(side)); },
    setDockSize(side,size) {
      if (Number.isFinite(size) && model().layout[side]?.size !== Math.max(100,size))
        patchDock(side,{size:Math.max(100,size)});
    },
    selectTab(id,index) { selectPanel(model().groups.find(g => g.id === id)?.panels[index]); },
    closePanel(key) { if (props.panels?.find(p => p.id === key)?.closable !== false) move(key,null); },
    removePanel(key) { move(key,null); },
    splitAt(group,panel,side) { move(panel,group,side); },
    toggleZoom(id) {
      const group = id == null || id === zoom() ? null : model().groups.find(g => g.id === id);
      if (group === undefined) return;
      zoom.set(group?.id ?? null);
      props.onZoomChange?.({group:zoom(),panel:group ? selected(group) : null});
    }
  };
  const host = Object.getOwnPropertyDescriptors(props);
  let area;
  host.ref = {value:ref => {
    area = ref;
    if (ref) Object.assign(ref,api);
    if (typeof props.ref?.set === "function") props.ref.set(ref);
    else props.ref?.(ref);
  }};
  const node = root(Object.defineProperties({},host));
  prop(node,"onLayout",e => { size.set(e.bounds.size); props.onLayout?.(e); });
  let drag;
  function start(tab,e) {
    if (props.locked) return;
    const pending = drag = {tab,x:e.pageX,y:e.pageY};
    area.measure().then(box => { if (drag === pending) pending.origin = box?.pagePosition; });
  }
  function hover(e) {
    if (!drag?.origin) return;
    if (!drag.started && Math.hypot(e.pageX-drag.x,e.pageY-drag.y) < 4) return;
    drag.started = true;
    const x = e.pageX-drag.origin.x, y = e.pageY-drag.origin.y;
    pointer.set({x,y,tab:drag.tab});
    for (const [group,local] of frames()) {
      const where = areaOf(group);
      if (compact() && (where !== "center" || presented())) continue;
      const region = geometry().regions.get(where);
      const rect = {...local,left:local.left+region.left,top:local.top+region.top};
      const dx = (x-rect.left)/rect.width, dy = (y-rect.top)/rect.height;
      if (!(dx >= 0 && dx < 1 && dy >= 0 && dy < 1)) continue;
      const side = compact() ? null : dx < .2 ? "left" : dx > .8 ? "right" : dy < .2 ? "top" : dy > .8 ? "bottom" : null;
      if (drop()?.group !== group || drop()?.side !== side) {
        const frame = {...rect};
        if (side === "left" || side === "right") frame.width /= 2;
        if (side === "top" || side === "bottom") frame.height /= 2;
        if (side === "right") frame.left += frame.width;
        if (side === "bottom") frame.top += frame.height;
        drop.set({group,side,frame});
      }
      return;
    }
    drop.set(null);
  }
  function finish(commit) {
    const target = drop(), from = drag;
    drag = undefined;
    pointer.set(null);
    drop.set(null);
    if (commit && from?.started && target) move(from.tab.panel,target.group,target.side);
  }

  // App renderers live in slots. Keep hit bounds and the layout of the
  // renderer independent, including when it returns multiple siblings.
  function slot(parent,children) {
    const hit = part(parent,null,() => ({flex:1}));
    const body = part(hit,null,() => ({flex:1}));
    content(body,children);
  }
  // A drawer changes presentation, never the layout's open flag. Keep
  // each side's clipping and positioning hosts for the lifetime of the
  // area, even when that side is dismissed or changes presentation.
  const planes = {center:node}, placed = new Set();
  each(node,() => {
    for (const side of edges) if (model().layout[side]) placed.add(side);
    return [...placed];
  },side => side,side => {
    const popup = () => compact() && isOpen(side);
    const backdrop = createView(), drawer = createView();
    const partName = side === "bottom" ? "sheet" : "drawer";
    bindProp(backdrop,"class",() => props.backdropClass);
    bindProp(backdrop,"style",() => popup() ? {...props.backdropStyle,position:"absolute",
      left:0,top:0,bottom:0,right:0,zIndex:1} : {display:"none"});
    prop(backdrop,"onPress",() => setDockOpen(side,false));
    bindProp(drawer,"class",() => compact() ? props[partName+"Class"] : "");
    bindProp(drawer,"style",() => {
      const rect = geometry().regions.get(side);
      if (!rect) return {display:"none"};
      return {...(compact() ? props[partName+"Style"] : null),position:"absolute",...rect,zIndex:compact() ? 2 : 0};
    });
    const clip = part(drawer,null,() => ({flex:1,overflow:"hidden"}));
    const pane = part(clip,() => props.dockClass,() => ({flex:1,...props.dockStyle}));
    planes[side] = part(pane,null,() => ({flex:1,position:"relative"}));
    return [backdrop,drawer];
  });
  cond(node,() => compact() && !!presented(),() => {
    keymap.bind("escape",() => presented.set(null),{when:"always",overFocused:true});
  });
  // Each owns the rendered subtree. Only move its host when the placement
  // changes, so moving between a dock and the center retains the panel VM.
  function place(child,group) {
    let parent;
    effect(() => {
      const target = planes[areaOf(group())];
      if (target != null && parent !== target) insert(parent = target,child);
    });
  }
  const heights = signal(new Map());
  const displayed = computed(() => {
    const groups = model().groups, target = single();
    return target == null ? groups : groups.filter(g => areaOf(g.id) !== "center" || g.id === target);
  });
  const tabOf = (group,index,shown) => {
    const panel = group.panels[index];
    return {panel,index,group:group.id,active:panel === shown,
      closable:props.panels?.find(p => p.id === panel)?.closable !== false,zoomed:zoom() === group.id};
  };
  each(node,displayed,g => compact() && areaOf(g.id) === "center" ? "compact" : g.id,read => {
    const group = createView();
    bindProp(group,"class",() => props.groupClass);
    bindProp(group,"style",() => ({...props.groupStyle,position:"absolute",...(frames().get(read().id) ?? {display:"none"})}));
    const bar = part(group,() => props.tabBarClass,() => ({flexDirection:"row",...props.tabBarStyle}));
    const height = signal(0);
    prop(bar,"onLayout",e => height.set(e.bounds.size.height));
    effect(() => {
      const id = read().id, h = height();
      if (h && heights().get(id) !== h) heights.set(new Map(heights()).set(id,h));
    });
    const current = () => tabOf(read(),read().activeIndex,selected(read()));
    function accessory(name) {
      if (!(name in props)) return;
      each(bar,() => current().panel == null ? [] : [current()], tab => JSON.stringify(tab),
        tab => props[name]?.(tab));
    }
    accessory("renderTabBarPrefix");
    const port = element("scroll");
    prop(port,"horizontal",true);
    prop(port,"scrollbar",false);
    prop(port,"style",{flex:1,minWidth:0});
    const strip = Tabs({style:{flexDirection:"row",height:"100%",flexShrink:0}});
    insert(port,strip);
    insert(bar,port);
    let scroll, width = 0, offset = 0, activeBounds;
    function reveal() {
      if (!activeBounds || !width || !scroll) return;
      const left = activeBounds.origin.x, right = left + activeBounds.size.width;
      const next = Math.max(0,left < offset ? left : right > offset + width ? Math.min(left,right-width) : offset);
      if (next !== offset) scroll.scrollTo({x:offset = next,animated:false});
    }
    prop(port,"ref",value => { scroll = value; },"scroll");
    prop(port,"onLayout",e => { width = e.bounds.size.width; reveal(); });
    prop(port,"onScroll",e => { offset = e.offset.x; });
    each(strip,() => {
      const shown = selected(read());
      const groups = compact() && areaOf(read().id) === "center" ? centers() : [read()];
      return groups.flatMap(g => g.panels.map((_,i) => tabOf(g,i,shown)));
    },tab => JSON.stringify(tab),tab => {
      const item = Tab({role:"tab",selected:tab.active,get class(){return props.tabClass;},
        get style(){return {flexShrink:0,...props.tabStyle};},onPress:() => selectPanel(tab.panel)});
      slot(item,props.renderTab ? props.renderTab(tab) : tab.panel);
      if (tab.active) prop(item,"onLayout",e => { activeBounds = e.bounds; reveal(); });
      prop(item,"onTouchStart",e => start(tab,e));
      prop(item,"onTouchMove",hover);
      prop(item,"onTouchEnd",() => finish(true));
      prop(item,"onTouchCancel",() => finish(false));
      return item;
    });
    accessory("renderToolbar");
    place(group,() => read().id);
  },true);
  each(node,() => [...model().panels.keys()],key => key,key => {
    const panel = createView();
    bindProp(panel,"class",() => props.contentClass);
    bindProp(panel,"style",() => {
      const group = model().panels.get(key);
      const rect = group && frames().get(group.id);
      if (!rect || selected(group) !== key) return {display:"none"};
      const header = heights().get(group.id) ?? 0;
      return {...props.contentStyle,position:"absolute",...rect,top:rect.top+header,height:Math.max(0,rect.height-header)};
    });
    prop(panel,"role","tabpanel");
    const placed = part(panel,null,() => ({position:"absolute",top:0,right:0,bottom:0,left:0}));
    slot(placed,props.renderPanel?.({id:key}));
    place(panel,() => model().panels.get(key)?.id);
  });
  // The same splitter event path and Zig sizing kernel as ResizablePanelGroup.
  // Snapshot once on down. During a drag update geometry, never rebuild the
  // panel model or send a layout edit for each pointer sample.
  each(node,() => geometry().handles,h => h.id+":"+h.axis+":"+h.index,read => {
    const {id,index,axis} = read(), vertical = () => axis === "vertical";
    const state = signal("idle"), band = createView();
    bindProp(band,"style",() => ({position:"absolute",pointerEvents:"box-only",
      alignItems:"center",justifyContent:"center",...read().rect}));
    bindProp(band,"disabled",() => !!props.locked);
    bindProp(band,"accessibilityLabel",() => props.handleAccessibilityLabel);
    effect(() => {
      const h = read(), length = h.lengths[index];
      splitter(band,vertical(),Math.min(length,100),h.space,length);
    });
    let snapshot;
    function begin(position) {
      if (props.locked || snapshot) return;
      const {lengths,space} = read();
      const sizes = new Float64Array(lengths.length * 5);
      lengths.forEach((n,i) => {
        sizes[5*i] = sizes[5*i+4] = n;
        sizes[5*i+1] = Math.min(n,100);
        sizes[5*i+2] = space;
      });
      snapshot = {position,sizes,lengths};
      state.set("pressed");
    }
    function adjust(position) {
      if (!snapshot || props.locked) return;
      state.set("dragging");
      const data = snapshot.sizes;
      resizePanels(data.buffer,index,position-snapshot.position);
      const sizes = snapshot.lengths.map((_,i) => data[i*5+4]);
      resizing.set({id,sizes});
    }
    function end(commit) {
      if (!snapshot) return;
      const last = snapshot, final = resizing();
      snapshot = undefined;
      state.set("idle");
      if (final?.id !== id) return;
      batch(() => {
        resizing.set(null);
        if (commit && !props.locked && final.sizes.some((v,i) => v !== last.lengths[i]))
          edit(g => g,final);
      });
    }
    prop(band,"__onSplitter",action => {
      if (snapshot || props.locked) return;
      if (action >= 2) state.set(action === 2 ? "hovered" : "idle");
      else { begin(0); adjust(action === 0 ? 10 : -10); end(true); }
    });
    const position = e => vertical() ? e.pageY : e.pageX;
    prop(band,"onTouchStart",e => { e.stopPropagation(); begin(position(e)); });
    prop(band,"onTouchMove",e => { e.stopPropagation(); adjust(position(e)); });
    prop(band,"onTouchEnd",e => { e.stopPropagation(); end(true); });
    prop(band,"onTouchCancel",e => { e.stopPropagation(); end(false); });
    cleanup(() => end(false));
    handleGrip(band,props,vertical,index,state);
    place(band,() => id);
  },true);
  each(node,() => drop() ? [drop()] : [], d => d, d => {
    const overlay = createView();
    prop(overlay,"class",props.dropIndicatorClass);
    prop(overlay,"style",{...props.dropIndicatorStyle,position:"absolute",...d.frame,pointerEvents:"none"});
    if (props.renderDropIndicator) slot(overlay,props.renderDropIndicator(d));
    return overlay;
  });
  if (props.renderDragPreview) cond(node,() => !!pointer(),() => {
    const ghost = createView();
    bindProp(ghost,"style",() => ({position:"absolute",left:pointer()?.x,top:pointer()?.y,pointerEvents:"none"}));
    content(ghost,props.renderDragPreview(pointer().tab));
    return ghost;
  });
  return node;
}
