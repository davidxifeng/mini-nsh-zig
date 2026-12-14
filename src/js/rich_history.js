// Keep the ordinary undo path a persistent snapshot swap. Only a skipped
// transaction needs remapping. Each local range refers to its pre-step
// document, so the inverse slice can be taken lazily when popping the event.
function richHistoryRecord(frame,doc,change) {
  if (change?.ops) {
    for (const op of change.ops) frame.ops.push(op);
    return;
  }
  if (!change || change.before.length !== 2 || change.multiple) {
    frame.opaque = true;
    return;
  }
  const [from,to] = change.before, end = change.after[1];
  const prev = frame.ops.at(-1);
  if (prev?.doc && prev.end >= from && prev.from <= to) {
    prev.from = Math.min(prev.from,from);
    prev.to += Math.max(0,to-prev.end);
    prev.end = end+Math.max(0,prev.end-to);
  } else frame.ops.push({doc,from,to,end});
}

// A skipped step never owns a document. Mirror distances link a local map
// to its inverse even when the pair moves down to an older undo group.
function richHistoryMap(maps,start,pos,assoc) {
  let across = false, deleted = false;
  for (let i=start; i<maps.length; ++i) {
    const {from,to,end,mirror} = maps[i];
    if (from===undefined || pos < from) continue;
    if (pos > to) { pos += end-to; continue; }
    if (mirror && pos !== (assoc < 0 ? from : to)) {
      i += mirror;
      pos = maps[i].from+pos-from;
      continue;
    }
    if (pos > from && pos < to) across = true;
    if (pos !== (assoc < 0 ? from : to)) deleted = true;
    const right = from===to ? assoc>0 : pos===from ? false : pos===to || assoc>0;
    pos = right ? end : from;
  }
  return {pos,across,deleted};
}

function richHistorySkip(session,steps) {
  const maps = [];
  for (const step of steps ?? []) {
    if (step.stepType!=="replace" && step.stepType!=="replaceAround") continue;
    const {from,to,slice} = step;
    let size = -(slice?.openStart ?? 0)-(slice?.openEnd ?? 0);
    for (const node of slice?.content ?? []) size += richNodeSize(node,session.atomTypes);
    if (step.stepType === "replace") maps.push({from,to,end:from+size});
    if (step.stepType === "replaceAround") {
      const shift = from+step.insert-step.gapFrom;
      maps.push({from,to:step.gapFrom,end:from+step.insert},
        {from:step.gapTo+shift,to:to+shift,end:step.gapTo+shift+size-step.insert});
    }
  }
  if (session.lastChange) {
    const {after} = session.lastChange, ranges = [];
    for (let i=0; i<after.length; i+=2) {
      const a = richHistoryMap(maps,0,after[i],1).pos;
      const b = richHistoryMap(maps,0,after[i+1],-1).pos;
      if (a<=b) ranges.push(a,b);
    }
    session.lastChange.after = ranges;
  }
  richQueueMaps(session.past.at(-1),maps);
  richQueueMaps(session.future.at(-1),maps);
}

function richQueueMaps(frame,maps) {
  if (!frame || !maps || frame.opaque) return;
  for (const map of maps) frame.ops.push(map);
  frame.mapped = true;
}

// Slice between the resolved endpoints, preserving open wrappers only
// below their deepest shared parent. Never copy an untouched subtree.
function richHistorySlice(session,{doc,from,to}) {
  if (from===to) return;
  const source = Object.create(session);
  source._doc = doc;
  source.index = richIndex(doc,source);
  const left=[], right=[];
  const a=source.position(from,left), b=source.position(to,right);
  let depth=0, base=0;
  while (depth<a.depth && depth<b.depth && left[depth].index===right[depth].index) {
    const child = left[++depth].parent;
    base = source.index.containers.get(child).pos+1;
  }
  function cut(parent,at) {
    const out=[];
    for (const child of parent.content ?? []) {
      if (at>=to) break;
      const end=at+richNodeSize(child,session.atomTypes);
      if (end>from) {
        if (from<=at && end<=to) out.push(child);
        else if (child.type==="text") out.push({...child,text:child.text.slice(Math.max(0,from-at),to-at)});
        else out.push({...child,content:cut(child,at+1)});
      }
      at=end;
    }
    return out;
  }
  return {content:cut(left[depth].parent,base),openStart:a.depth-depth,openEnd:b.depth-depth};
}

function richRestore(session,frame) {
  const {ops,selection} = frame;
  const reverse = {doc:session._doc,selection:session.selection,ops:[]};
  if (!frame.mapped || frame.opaque) {
    reverse.opaque = frame.opaque;
    if (!frame.opaque) for (let i=ops.length-1; i>=0; --i) {
      const {from,to,end,format,inverse} = ops[i], doc = ops[i+1]?.doc ?? session._doc;
      reverse.ops.push(format ? {doc,format:inverse,inverse:format} : {doc,from,to:end,end:to});
    }
    return {doc:frame.doc,selection,reverse};
  }

  // As in nsh's Branch::pop_event, walk backwards, mapping each inverse
  // through subsequent steps and already applied inverses. A fully covered
  // change consumes its history event without creating a spurious redo.
  const maps = ops.map(({from,to,end,mirror})=>({from,to,end,mirror}));
  const draft = Object.create(session);
  for (let i=ops.length-1; i>=0; --i) {
    const op = ops[i];
    if (!op.doc) continue;
    if (op.format) {
      const step = {...op.inverse};
      if (step.from!==undefined) {
        const a=richHistoryMap(maps,i+1,step.from,1), b=richHistoryMap(maps,i+1,step.to,-1);
        if (a.deleted && b.deleted || a.pos>=b.pos) continue;
        step.from=a.pos;
        step.to=b.pos;
      } else if (step.pos!==undefined) {
        const point=richHistoryMap(maps,i+1,step.pos,1);
        if (point.deleted) continue;
        step.pos=point.pos;
      }
      const {doc,inverse} = richFormatStep(draft,step);
      reverse.ops.push({doc:draft._doc,format:step,inverse});
      draft._doc=doc;
      draft.index=richIndex(doc,draft);
      continue;
    }
    const left = richHistoryMap(maps,i+1,op.from,1);
    const right = richHistoryMap(maps,i+1,op.end,-1);
    if (left.across && right.across) continue;
    const from=left.pos, to=Math.max(from,right.pos), end=from+op.to-op.from;
    const step={stepType:"replace",from,to,slice:richHistorySlice(session,op)};
    let result;
    try { result=richReplaceStep(draft,step); }
    catch (error) {
      if (error instanceof RichFitError) continue;
      throw error;
    }
    reverse.ops.push({doc:draft._doc,from,to,end});
    maps[i].mirror = maps.length-i;
    maps.push({from,to,end});
    draft._doc=result.doc;
    draft.index=result.prepared;
    draft.selection=result.selection;
  }
  const mapped = p=>richHistoryMap(maps,0,p,1);
  return {doc:draft._doc,prepared:draft.index,maps,reverse:reverse.ops.length ? reverse : null,
    selection:richMapSelection(selection,draft.index,p=>mapped(p).pos,p=>mapped(p).across)};
}
