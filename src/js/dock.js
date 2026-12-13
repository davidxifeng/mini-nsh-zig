// Center tree geometry is independent of panel ownership. Like NSH, keep the
// panels in one keyed collection so moving a tab never disposes its contents.
function dockFrames(node, rect, frames) {
  if (node.type === "tabs") {
    frames.set(node.id,rect);
    return;
  }
  const row = node.axis === "horizontal";
  const along = row ? "width" : "height", origin = row ? "left" : "top";
  let fixed = 0, flexible = 0;
  const lengths = node.children.map((_,i) => {
    const size = node.sizes?.[i];
    if (size == null) { flexible++; return null; }
    fixed += Math.max(0,size);
    return Math.max(0,size);
  });
  const space = rect[along];
  const scale = fixed && (!flexible || fixed > space) ? space/fixed : 1;
  let offset = rect[origin];
  node.children.forEach((child,i) => {
    const length = lengths[i] == null ? Math.max(0,space-fixed)/flexible : lengths[i]*scale;
    dockFrames(child,{...rect,[origin]:offset,[along]:length},frames);
    offset += length;
  });
}

export function DockArea(props) {
  let nextId = 1;
  const empty = () => ({type:"split",axis:"horizontal",children:[]});
  const local = signal(props.defaultLayout ?? {center:empty()});
  const zoom = signal(null), size = signal(null), pointer = signal(null), drop = signal(null);
  const ids = new WeakMap();
  const model = computed(() => {
    const layout = props.layout ?? local(), groups = [], panels = new Map();
    function scan(node) {
      if (node.id != null) nextId = Math.max(nextId,node.id+1);
      if (node.type === "split") node.children.forEach(scan);
    }
    function visit(item) {
      let id = item.id ?? ids.get(item);
      if (id == null) ids.set(item,id = nextId++);
      if (item.type === "split") return {...item,id,children:item.children.map(visit)};
      const group = {...item,id,activeIndex:Math.max(0,Math.min(item.panels.length-1,item.activeIndex ?? 0))};
      groups.push(group);
      for (const key of group.panels) {
        if (panels.has(key)) throw TypeError("Duplicate dock panel " + key);
        panels.set(key,group);
      }
      return group;
    }
    scan(layout.center);
    const center = visit(layout.center);
    return {layout:{...layout,center},groups,panels};
  });
  const focus = signal(null);
  const single = computed(() => {
    const groups = model().groups, focused = zoom();
    if (groups.some(g => g.id === focused)) return focused;
    if (props.compact ?? (size() != null && size().width < 600))
      return groups.find(g => g.id === focus())?.id ?? groups[0]?.id;
  });
  const frames = computed(() => {
    const result = new Map(), rect = {left:0,top:0,...size()};
    if (single() != null) result.set(single(),rect);
    else if (size()) dockFrames(model().layout.center,rect,result);
    return result;
  });
  const selected = g => g.panels[g.activeIndex];
  let active = new Set();
  effect(() => {
    const shown = new Set();
    for (const group of model().groups)
      if ((single() == null || single() === group.id) && selected(group) != null) shown.add(selected(group));
    untracked(() => {
      for (const panel of active) if (!shown.has(panel)) props.onPanelActiveChange?.({panel,active:false});
      for (const panel of shown) if (!active.has(panel)) props.onPanelActiveChange?.({panel,active:true});
      active = shown;
    });
  });

  function edit(transform) {
    const {layout} = model();
    function walk(node) {
      if (node.type === "tabs") return transform(node);
      const children = [], sizes = [];
      node.children.forEach((child,i) => {
        const next = walk(child);
        if (next) { children.push(next); sizes.push(node.sizes?.[i] ?? null); }
      });
      return children.length ? {...node,children,sizes} : null;
    }
    const next = {...layout,center:walk(layout.center) ?? empty()};
    if (props.layout == null) local.set(next);
    props.onLayoutChange?.({layout:next});
  }
  function selectPanel(panel) {
    const target = model().panels.get(panel);
    if (!target) return;
    focus.set(target.id);
    if (selected(target) !== panel)
      edit(g => g === target ? {...g,activeIndex:g.panels.indexOf(panel)} : g);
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
    for (const [group,rect] of frames()) {
      const dx = (x-rect.left)/rect.width, dy = (y-rect.top)/rect.height;
      if (!(dx >= 0 && dx < 1 && dy >= 0 && dy < 1)) continue;
      const side = dx < .2 ? "left" : dx > .8 ? "right" : dy < .2 ? "top" : dy > .8 ? "bottom" : null;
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
  const heights = signal(new Map());
  each(node,() => model().groups,g => g.id,(read) => {
    const id = read().id;
    const group = createView();
    bindProp(group,"class",() => props.groupClass);
    bindProp(group,"style",() => ({...props.groupStyle,position:"absolute",...(frames().get(id) ?? {display:"none"})}));
    const bar = Tabs({get class(){return props.tabBarClass;},get style(){return {flexDirection:"row",...props.tabBarStyle};}});
    prop(bar,"onLayout",e => {
      const h = e.bounds.size.height;
      if (heights().get(id) !== h) heights.set(new Map(heights()).set(id,h));
    });
    insert(group,bar);
    each(bar,() => read().panels.map((panel,index) => ({panel,index,group:id,active:index === read().activeIndex})),
      tab => JSON.stringify([tab.panel,tab.active]),tab => {
        const item = Tab({role:"tab",selected:tab.active,get class(){return props.tabClass;},
          get style(){return props.tabStyle;},onPress:() => selectPanel(tab.panel)});
        slot(item,props.renderTab ? props.renderTab(tab) : tab.panel);
        prop(item,"onTouchStart",e => start(tab,e));
        prop(item,"onTouchMove",hover);
        prop(item,"onTouchEnd",() => finish(true));
        prop(item,"onTouchCancel",() => finish(false));
        return item;
      });
    return group;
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
    content(panel,props.renderPanel?.({id:key}));
    return panel;
  });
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
