import {effect as __overlayEffect,keymap as __overlayKeys} from "nsh";

// Resolve all geometry in one effect so switching between a ref and a
// viewport rect never exposes a partially updated anchor to layout.
function __nsh_overlay(node, props) {
  const rest = Object.getOwnPropertyDescriptors(props);
  for (const key of ["anchor","offset","placement","align","margin","onPosition","onPressOutside","onCancel"])
    delete rest[key];
  if (props.onPosition) {
    rest.onLayout = {enumerable:true,value:event=>{
      props.onLayout?.(event);
      const position = __rt.popupInfo(node);
      if (position) props.onPosition?.({bounds:event.bounds,...position});
    }};
  }
  __rt.spread(node,Object.create(null,rest));
  if ("anchor" in props) __overlayEffect(()=>{
    const a = props.anchor, p = a?.origin ?? a;
    __rt.popup(node,0,a?.id ?? 0,["top","bottom","left","right"].indexOf(props.placement ?? "bottom"),
      ["start","center","end"].indexOf(props.align ?? "center"),props.offset ?? 0,props.margin,
      false,p?.x,p?.y,a?.size?.width,a?.size?.height);
  });
  if ("onPressOutside" in props) __rt.prop(node,"__outside",event=>props.onPressOutside?.(event));
  if (props.onCancel) __overlayKeys.bind("escape",()=>props.onCancel?.(),{when:"always",overFocused:true});
  if (props.onPressOutside || props.onCancel) __rt.prop(node,"__host",function(name, payload) {
    if (name!=="onPressOutside" && name!=="onCancel") return;
    const fn=props[name];
    if (arguments.length===1) return typeof fn==="function";
    if (!fn) return false;
    if (name==="onPressOutside") fn(payload); else fn();
    return true;
  });
}
