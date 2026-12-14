// Flatten only when the item graph changes. Each subtree occupies a
// contiguous interval. An iterative stack also handles deeply nested input.
import { treeRows, listSlot } from "nsh:rt";

function treeIndex(items) {
  const nodes=[], index=new Map();
  const stack=[{items:items??[],parent:-1,next:0}];
  let repeated;
  while (stack.length) {
    const frame=stack[stack.length-1];
    if (frame.next>=frame.items.length) {
      if (frame.parent>=0) nodes[frame.parent].end=nodes.length;
      stack.pop();
      continue;
    }
    const item=frame.items[frame.next++], at=nodes.length;
    const {id,label,children}=item;
    if (index.has(id)) repeated??=id;
    else index.set(id,at);
    nodes.push({id,label,parent:frame.parent,depth:stack.length-1,at,end:at+1,
      folder:!!(item.expandable||children?.length),disabled:!!item.disabled});
    if (children?.length) stack.push({items:children,parent:at,next:0});
  }
  if (repeated!=null) console.warn("Tree: repeated id "+repeated+"; only its first item can expand or be selected");
  return {nodes,index,ends:Uint32Array.from(nodes,n=>n.end),opened:[]};
}

function treeSource(flat,expanded,last) {
  const {nodes,index,ends}=flat;
  for (const i of flat.opened) ends[i]=nodes[i].end;
  flat.opened=[];
  for (const id of expanded) {
    const i=index.get(id);
    if (nodes[i]?.folder) {
      ends[i]|=0x80000000;
      flat.opened.push(i);
    }
  }
  const length=treeRows(ends.buffer);
  const rows=new Uint32Array(length+2);
  const same=last?.flat===flat;
  if (same) treeRows(ends.buffer,rows.buffer,last.rows.buffer);
  else treeRows(ends.buffer,rows.buffer);
  // The first two words describe the common prefix and suffix. Older
  // snapshots can be freed immediately after a List consumes this one.
  const revision=same ? last.revision+1 : 0;
  return {flat,rows,length,revision,
    at(row) {return nodes[rows[row+2]];},
    spliceFrom(prev) {
      if (prev?.flat===flat && prev.revision+1===revision)
        return [rows[0],prev.length-rows[0]-rows[1],length-rows[0]-rows[1]];
    },
    rowOf(n) {
      if (n==null) return -1;
      let lo=0,hi=length;
      while (lo<hi) {
        const mid=(lo+hi)>>>1;
        if (rows[mid+2]<n) lo=mid+1; else hi=mid;
      }
      return rows[lo+2]===n ? lo : -1;
    },
    near(n) {
      while (n!=null && n>=0) {
        const row=this.rowOf(n);
        if (row>=0) return row;
        n=nodes[n]?.parent;
      }
      return -1;
    },
    step(from,direction,prefix) {
      let row=from<0 ? (direction>0?0:length-1) : (from+direction+length)%length;
      for (let i=0;i<length;i++) {
        const n=this.at(row);
        if (!n.disabled && (!prefix || n.label.slice(0,prefix.length+1).toLowerCase().startsWith(prefix))) return n;
        row=(row+direction+length)%length;
      }
    },
  };
}

export function Tree(props) {
  const node=createView(), list=element("list");
  const owned=signal(props.defaultExpanded??[]), choice=signal(props.defaultSelected??null);
  const expanded=()=>props.expanded??owned();
  const chosen=()=>props.selected===undefined?choice():props.selected;
  const flat=computed(()=>treeIndex(props.items));
  const focused=signal(false), mounted=new Map();
  let previous,ref,visible,pending,live=true;
  const source=computed(()=>previous=treeSource(flat(),expanded(),previous));
  const selected=computed(()=>flat().nodes[flat().index.get(chosen())]);
  const cursor=computed(()=>{
    const rows=source(), row=rows.near(selected()?.at);
    return row<0 ? rows.step(-1,1) : rows.at(row);
  });
  const active=()=>focused()&&!props.disabled;
  const open=n=>!!(flat().ends[n.at]&0x80000000);
  const focus=()=>{if (live && !props.disabled && !focused()) prop(node,"__focus",true);};
  cleanup(()=>{ live=false; previous=ref=undefined; mounted.clear(); });
  function bring() {
    if (!live || pending==null || !ref || !visible) return;
    const rows=source(), row=rows.rowOf(rows.flat.index.get(pending));
    if (row<0) return;
    pending=null;
    const [first,end]=visible;
    if (row<first || row>=end)
      ref.scrollToIndex({index:row,viewPosition:row<first?0:1,animated:false});
  }
  function change(ids,added,removed) {
    if (props.expanded==null) owned.set(ids);
    props.onExpandedChange?.({expanded:ids});
    for (const id of added) props.onExpand?.({id});
    if (removed!=null) props.onCollapse?.({id:removed});
  }
  function revealItem(id) {
    if (!live) return;
    const f=flat(), n=f.nodes[f.index.get(id)];
    if (!n) {console.warn("Tree.revealItem: unknown id "+id);return;}
    const added=[];
    for (let p=n.parent;p>=0;p=f.nodes[p].parent) if (!open(f.nodes[p])) added.push(f.nodes[p].id);
    pending=id;
    if (added.length) change([...expanded(),...added.reverse()],added);
    else bring();
  }
  function toggle(n) {
    if (!n?.folder || n.disabled || flat().index.get(n.id)!==n.at) return;
    if (open(n)) change(expanded().filter(id=>id!==n.id),[],n.id);
    else change([...expanded(),n.id],[n.id]);
  }
  function select(n,key=true) {
    if (!n || n.disabled || !live || props.disabled) return;
    if (chosen()!==n.id) {
      if (props.selected===undefined) choice.set(n.id);
      props.onSelectedChange?.({selected:n.id});
    }
    if (key) {pending=n.id;bring();}
  }
  function press(n,clicks) {
    if (!live || props.disabled || n.disabled) return;
    select(n,false);
    toggle(n);
    focus();
    if (clicks===2) props.onAction?.({id:n.id});
  }
  function move(dir,edge=false) {
    const rows=source();
    select(rows.step(edge?-1:rows.near(selected()?.at),dir));
  }
  function branch(right) {
    const n=cursor();
    if (!n) return;
    if (n.folder && !n.disabled && right!==open(n)) return toggle(n);
    const {nodes}=flat();
    if (right && n.folder && !n.disabled) {
      for (let i=n.at+1;i<n.end;i=nodes[i].end) if (!nodes[i].disabled) return select(nodes[i]);
    } else if (!right && n.parent>=0 && !nodes[n.parent].disabled) select(nodes[n.parent]);
    else if (!selected()) select(n);
  }
  cond(node,active,()=>{
    const opts={when:"notEditing",overFocused:true};
    keymap.bind({down:()=>move(1),up:()=>move(-1),right:()=>branch(true),left:()=>branch(false)},{...opts,repeat:true});
    const space=()=>toggle(cursor());
    keymap.bind({home:()=>move(1,true),end:()=>move(-1,true),space,enter:()=>{
      const n=cursor();
      if (n?.folder) toggle(n);
      else if (n&&!n.disabled) props.onAction?.({id:n.id});
    }},opts);
    bindPrefix((prefix,cycle)=>{
      const rows=source(), row=rows.near(selected()?.at);
      select(rows.step(cycle?row:row-1,1,prefix.toLowerCase()));
    },space);
  },null,true);
  componentHost(node,props,["ref","focusable","role","accessibilityState"]);
  for (const k of ["style","disabled"]) forward(node,props,k);
  forwardClasses(node,props);
  bindProp(node,"role",()=>props.role ?? "tree");
  bindProp(node,"focusable",()=>props.focusable ?? !props.disabled);
  bindProp(node,"accessibilityState",()=>props.accessibilityState ?? {disabled:!!props.disabled});
  prop(node,"onFocus",()=>focused.set(true));
  prop(node,"onBlur",()=>focused.set(false));
  prop(list,"ref",value=>{ref=value;},true);
  bindProp(list,"class",()=>props.listClass);
  bindProp(list,"style",()=>({flexGrow:1,flexShrink:1,minHeight:0,...props.listStyle}));
  // Move the two highlights between the affected mounted cells. Neither
  // selection nor focus rebuilds the projection or re-runs renderItem.
  function light(read,key) {
    let before;
    effect(()=>{
      const next=read();
      if (before===next) return;
      mounted.get(before)?.[key].set(false);
      before=next;
      mounted.get(next)?.[key].set(true);
    });
  }
  const lit=()=>active()?cursor():null;
  light(selected,"selected");
  light(lit,"focused");
  function render(n) {
    const row=createView(), {label,id,depth,folder,disabled}=n;
    const state={selected:signal(selected()===n),focused:signal(lit()===n)};
    mounted.set(n,state);
    cleanup(()=>{if (mounted.get(n)===state) mounted.delete(n);});
    prop(row,"role","treeitem");
    prop(row,"accessibilityLabel",label);
    prop(row,"accessibilityLevel",depth+1);
    prop(row,"focusable",false);
    const locked=()=>!!(props.disabled||disabled);
    bindProp(row,"disabled",locked);
    bindProp(row,"__dataFlags",()=>state.focused()?256:0);
    bindProp(row,"accessibilityState",()=>{
      if (folder) source();
      return {selected:state.selected(),disabled:locked(),expanded:folder?open(n):undefined};
    });
    const classes=()=>project(project(props.itemClass,"selected:",state.selected()),"focus:",state.focused());
    bindProp(row,"class",classes);
    if ("itemStyle" in props) bindProp(row,"style",()=>props.itemStyle);
    prop(row,"onPress",e=>press(n,e.clickCount));
    if (props.renderItem) content(row,props.renderItem({id,label,depth,folder,disabled}));
    else content(row,label,classes);
    return row;
  }
  let lastFlat;
  effect(()=>{
    const rows=source();
    if (rows.flat===lastFlat && props.reveal && !reduceMotion())
      ref?.animateLayout({type:"spring",stiffness:revealOmega*revealOmega,damping:2*revealOmega,mass:1});
    lastFlat=rows.flat;
  });
  optionList(list,source,28,3,item=>()=>{
    const n=item();
    return n?untracked(()=>render(n)):null;
  },true);
  if ("header" in props) listSlot(list,0,()=>props.header);
  if ("empty" in props) listSlot(list,2,()=>props.empty);
  observeList(list,{itemVisibleThreshold:0.995},(first,end)=>{visible=[first,end];bring();});
  effect(()=>{source();untracked(bring);});
  insert(node,list);
  optionRef(node,props.ref,{focus,revealItem});
  return node;
}
