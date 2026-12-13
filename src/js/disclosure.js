// A reveal owns one clip. Layout commits the final height once, then
// the platform moves the affected frames. Only closing needs a timer.
import { remove as detachSlot } from "nsh";
import { settleMs } from "nsh:rt";
const revealOmega=2*Math.PI/0.18;

function disclosure(node,props,open,contentSlot) {
  const mounted=signal(!!open());
  let ref, timer, previous=mounted.peek();
  prop(node,"ref",value=>{ref=value;});
  cleanup(()=>{clearTimeout(timer);ref=null;});
  bindProp(node,"accessibilityElementsHidden",()=>!open());
  bindProp(node,"style",()=>{
    const style=flattenStyle(props.style);
    if (!props.reveal) return open()?style:{...style,display:"none"};
    if (open()) return {...style,overflow:"hidden"};
    return {...style,overflow:"hidden",height:0,pointerEvents:"none",...(mounted()?{}:{opacity:0})};
  });
  effect(()=>{
    const next=!!open();
    const animate=props.reveal && !reduceMotion();
    if (!animate) {
      clearTimeout(timer);
      previous=next;
      mounted.set(next);
      return;
    }
    if (next===previous) return;
    previous=next;
    clearTimeout(timer);
    const spring=untracked(()=>props.revealSpring);
    const k=spring?.stiffness??revealOmega*revealOmega;
    const d=spring?.damping??2*revealOmega;
    const m=spring?.mass??1;
    const duration=settleMs(k,d,m);
    if (duration>0) ref?.animateLayout({type:"spring",stiffness:k,damping:d,mass:m});
    if (next || !duration) mounted.set(next);
    else timer=setTimeout(()=>mounted.set(false),Math.ceil(duration));
  });
  // The app owns the slot state across visits. Attach a transparent
  // grouping node on demand and detach it at the end of the reveal.
  // keepMounted retains its place even while the panel is hidden.
  const needed=()=>mounted()||!!props.keepMounted;
  const created=signal(false);
  effect(()=>{if (needed()) created.set(true);});
  cond(node,created,()=>{
    const slot=element("region");
    content(slot,contentSlot());
    let attached=false;
    effect(()=>{
      const next=needed();
      if (next!==attached) {
        if (next) insert(node,slot);
        else detachSlot(slot);
        attached=next;
      }
    });
  },null,true);
}

export function Collapsible(props) {
  const node=root(props);
  content(node,props.children);
  if ("content" in props) {
    const clip=part(node);
    disclosure(clip,{
      get reveal(){return props.reveal;},
      get revealSpring(){return props.revealSpring;}
    },()=>props.open,()=>props.content);
  }
  return node;
}

const accordions=context(null), accordionItems=context(null);
export function Accordion(props) {
  const node=root(props);
  prop(node,"role","group");
  content(node,accordions.Provider({value:props,get children(){return props.children;}}));
  return node;
}
export function AccordionItem(props) {
  const group=accordions();
  const item={
    open:computed(()=>!!group?.value?.includes(props.value)),
    disabled:computed(()=>!!(props.disabled || group?.disabled)),
    toggle(){
      if (!group || item.disabled()) return;
      const values=group.value??[], id=props.value;
      const next=values.includes(id)?values.filter(v=>v!==id):group.multiple?[...values,id]:[id];
      group.onChange?.({value:next});
    }
  };
  const node=root(props);
  content(node,accordionItems.Provider({value:item,get children(){return props.children;}}));
  return node;
}
export function AccordionHeader(props) {
  const node=root(props);
  prop(node,"role","header");
  bindProp(node,"accessibilityLevel",()=>props.level??3);
  content(node,props.children);
  return node;
}
export function AccordionTrigger(props) {
  const item=accordionItems();
  const node=root(props,null,null,()=>({expanded:item?.open()??false}));
  prop(node,"role","button");
  if (item) {
    bindProp(node,"disabled",item.disabled);
    prop(node,"onPress",item.toggle);
  }
  content(node,props.children);
  return node;
}
export function AccordionPanel(props) {
  const item=accordionItems();
  const node=root(props);
  prop(node,"role","region");
  disclosure(node,props,item?.open??(()=>false),()=>props.children);
  return node;
}
