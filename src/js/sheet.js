import { sheetSettle } from "nsh:rt";

function sameDetent(a,b) {
  return a===b || (typeof a==="object" && a && typeof b==="object" && b &&
    a.height===b.height && a.fraction===b.fraction);
}

// The table is rebuilt only on a size or detents change. Dragging writes
// one native animated value. No per-move callback enters the VM.
function sheetStops(props,side,own,laid) {
  const list = computed(() => {
    const items = side()==="bottom" ? props.detents : null;
    if (!items?.length) return [];
    const room = windowSize().height;
    return items.map(value => {
      const h = value==="large" ? room : value==="medium" ? room/2 : value.height ?? room*value.fraction;
      return {value,height:Number.isFinite(h) ? Math.max(0,Math.min(room,h)) : 0};
    }).sort((a,b) => b.height-a.height);
  });
  const offsets = computed(() => Float64Array.from(list(), item => Math.max(0,laid()-item.height)));
  const index = computed(() => {
    const target = props.detent ?? own();
    const current = list().findIndex(item => sameDetent(item.value,target));
    return current < 0 ? list().length-1 : current;
  });
  function request(i) {
    if (!list()[i] || i===index()) return;
    const detent = list()[i].value;
    props.onDetentChange?.({detent});
    if (props.detent == null) own.set(detent);
  }
  return {list,offsets,index,request,height:laid,rest:() => offsets()[index()] ?? 0};
}

function sheetGrabber(panel,props,stops) {
  if (!("grabber" in props)) return;
  cond(panel,() => props.grabber,() => {
    const grip = createView();
    bindProp(grip,"class",() => props.grabberClass ?? "");
    bindProp(grip,"style",() => ({flexShrink:0,...flattenStyle(props.grabberStyle)}));
    bindProp(grip,"accessibilityLabel",() => props.grabberAccessibilityLabel);
    if (stops) {
      prop(grip,"accessible",true);
      prop(grip,"role","adjustable");
      prop(grip,"accessibilityActions",[{name:"increment"},{name:"decrement"}]);
      bindProp(grip,"accessibilityValue",() => {
        const max = stops.list().length-1;
        return max > 0 ? {min:0, max, now:max-stops.index()} : undefined;
      });
      prop(grip,"onAccessibilityAction",({actionName}) => {
        if (actionName==="increment") stops.request(stops.index()-1);
        if (actionName==="decrement") stops.request(stops.index()+1);
      });
      prop(grip,"onPress",() => stops.request(stops.index()===0 ? stops.list().length-1 : stops.index()-1));
    } else bindProp(grip,"accessible",() => props.grabberAccessibilityLabel != null);
    content(grip,props.grabberContent);
    return grip;
  });
}

function sheetDrag(drag,progress,height,away,stops,canClose) {
  const clamp = value => value.interpolate({inputRange:[0,1],outputRange:[0,1],extrapolate:"clamp"});
  if (!stops) {
    const ratio = clamp(drag.div(height));
    return {fade:clamp(progress.sub(ratio)), y:away.add(ratio.mul(height))};
  }
  const low = createAnimatedValue(0), limit = createAnimatedValue(1), span = createAnimatedValue(1);
  effect(() => {
    const bottom = stops.offsets().at(-1) ?? 0;
    const size = Math.max(1,stops.height());
    low.set(bottom);
    limit.set(canClose() ? size : Math.max(0.01,bottom));
    span.set(Math.max(1,size-bottom));
  });
  const stretch = drag.interpolate({inputRange:[-600,-300,-150,-75,-30,0],
    outputRange:[-41.9,-37.2,-30.3,-22.2,-12.3,0],extrapolate:"clamp"});
  const held = clamp(drag.div(limit)).mul(limit).add(stretch);
  const footer = clamp(drag.div(low.add(0.00001))).mul(low).mul(progress).mul(-1);
  return {fade:clamp(progress.sub(clamp(drag.sub(low).div(span)))),
    y:away.add(held.mul(progress)),footer};
}

export function Sheet(props) {
  return mountSheet(element("region"),props,popupState(props));
}

function mountSheet(owner,props,state,menu=false) {
  const mounted = signal(false);
  const own = !menu && ("detents" in props || "grabber" in props) ? signal(props.defaultDetent) : null;
  cond(owner, () => state.open() || mounted(), () => {
    mounted.set(true);
    const layer = element(menu ? "overlay" : "dialog");
    insert(owner, layer);
    if (!menu) {
      prop(layer, "autoFocus", props.autoFocus !== false);
      forward(layer, props, "accessibilityLabel");
      dismissOnEscape(state);
      hostControl(layer,{statusBarTranslucent:true}, {onCancel:()=>state.cancel("cancel","closeOnEscape")});
    }

    const shade = createView(), panel = createView();
    const side = () => props.side ?? "bottom";
    const ready = signal(false), settled = signal(false);
    const progress = createAnimatedValue(0), distance = createAnimatedValue(0);
    const away = progress.mul(-1).add(1).mul(distance);
    const laid = signal(0);
    const stops = own ? sheetStops(props,side,own,laid) : null;
    const canClose = () => menu || (side()==="bottom" && !!props.closeOnSwipe);
    const drag = menu || "closeOnSwipe" in props || stops ? createAnimatedValue(0) : null;
    const motion = drag ? sheetDrag(drag,progress,distance,away,stops,canClose) : {fade:progress,y:away};
    let generation = 0, opened = false;

    function complete(token, entering) {
      if (token !== generation) return;
      if (!entering) { mounted.set(false); return; }
      settled.set(true);
      if (!opened) {
        opened = true;
        props.onOpen?.();
      }
    }
    cleanup(() => {
      ++generation;
      if (opened) props.onClose?.();
    });

    if ("backdropTestID" in props) bindProp(shade,"testID",() => props.backdropTestID);
    if ("backdropClass" in props) bindProp(shade, "class", () => props.backdropClass);
    bindProp(shade, "style", () => {
      const style = flattenStyle(props.backdropStyle);
      const opacity = motion.fade.mul(style?.opacity ?? 1);
      // Keep the app's resting paint separate from the presentation graph.
      if (typeof style?.opacity === "number") opacity.__baseOpacity = style.opacity;
      return {position:"absolute",inset:0,...style,opacity};
    });
    prop(shade, "onPress", () => state.cancel("backdropPress","closeOnBackdropPress"));
    insert(layer, shade);

    if (!menu) componentHost(panel,props,["accessibilityLabel","onLayout"]);
    if ("popupClass" in props) bindProp(panel, "class", () => props.popupClass);
    bindProp(panel,"__clearsKeyboard",() => side() !== "top");
    bindProp(panel, "style", () => {
      const edge = side();
      const vertical = edge === "top" || edge === "bottom";
      const pin = vertical ? {left:0,right:0} : {top:0,bottom:0};
      const offset = edge === "top" || edge === "left" ? away.mul(-1) : away;
      const transform = [{translateX:vertical ? away.mul(0) : offset},
        {translateY:edge==="bottom" ? motion.y : vertical ? offset : away.mul(0)}];
      const largest = stops?.list()[0];
      if (menu) pin.maxHeight = windowSize().height;
      if (largest) pin.height = largest.height;
      const style = {position:"absolute",...pin,[edge]:0,...flattenStyle(props.popupStyle),transform};
      if (edge !== "top") {
        const lift = Math.max(0,keyboardFrame().height-safeArea().bottom);
        if (lift > 0) {
          style.bottom = lift;
          if (edge === "bottom") {
            const height = windowSize().height;
            const room = Math.max(0,height-lift-safeArea().top);
            const max = style.maxHeight;
            const limit = typeof max === "string" && max.endsWith("%") ? height*parseFloat(max)/100 : max;
            style.maxHeight = Number.isFinite(limit) ? Math.min(room,limit) : room;
          }
        }
      }
      return style;
    });
    prop(panel, "onLayout", event => {
      const {size} = event.bounds;
      laid.set(size.height);
      distance.set(side() === "left" || side() === "right" ? size.width : size.height);
      ready.set(true);
      if (!menu) props.onLayout?.(event);
    });

    if (drag) {
      const enabled = () => settled() && state.open() && (canClose() || stops?.list().length >= 2);
      bindProp(panel,"pan",() => enabled() ? {y:drag} : undefined);
      const restore = () => {
        const target = stops?.rest() ?? 0;
        if (reduceMotion() || !settled.peek()) drag.set(target);
        else drag.timing(target,{duration:280,easing:"easeOut"});
      };
      if (stops) effect(restore);
      bindProp(panel,"onPanEnd",() => enabled() ? event => {
        if (!state.open()) return;
        const rest = stops?.rest() ?? 0;
        const at = event.value?.y ?? rest;
        if (!event.cancelled && Math.abs(at-rest)>=0.5) {
          const offsets = stops?.offsets();
          const target = sheetSettle(offsets?.length ? offsets.buffer : new Float64Array([0]).buffer,
            Math.max(1,laid()),at,event.velocity.y,canClose());
          if (target < 0) state.cancel("swipe","closeOnSwipe");
          else if (stops && target!==stops.index()) stops.request(target);
        }
        if (state.open()) restore();
      } : undefined);
    }
    sheetGrabber(panel,props,stops);
    if (menu) {
      const level = menuContent(panel,props,state,true);
      hostControl(panel,{}, {onCancel:level.tree.cancel});
    } else content(panel, props.children);
    if ("footer" in props) {
      const footer = props.footer;
      if (footer != null && footer !== false) {
        const node = part(panel, () => props.footerClass, () => ({
          marginTop:"auto",flexShrink:0,...flattenStyle(props.footerStyle),
          ...(motion.footer ? {transform:[{translateY:motion.footer}]} : {})
        }));
        placeSlot(node,footer);
      }
    }
    insert(layer, panel);
    effect(() => {
      const entering = state.open();
      const token = ++generation;
      if (!ready() && entering) return;
      settled.set(false);
      if (reduceMotion()) {
        drag?.set(stops?.rest() ?? 0);
        progress.set(entering ? 1 : 0);
        complete(token,entering);
      } else {
        const options = entering ? {duration:280,easing:"easeOut"} : {duration:200,easing:"easeIn"};
        if (drag && !stops) drag.timing(0,options);
        progress.timing(entering ? 1 : 0,options).then(() => complete(token,entering));
      }
    });
  });
  return owner;
}
