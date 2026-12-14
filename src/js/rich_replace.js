// A ReplaceAroundStep preserves a flat fragment of the old document. Insert
// it into the detached slice before validating the new wrappers, since even
// a required child (e.g. the first paragraph of a list item) can be the gap.
function richInsertGap(session,nodes,offset,gap) {
  const out = [];
  let i = 0;
  for (; i<nodes.length && offset; ++i) {
    const node = nodes[i], size = richNodeSize(node,session.atomTypes);
    if (offset >= size) {
      out.push(node);
      offset -= size;
    } else if (node.type !== "text") {
      node.content = richInsertGap(session,node.content ?? [],offset-1,gap);
      return nodes;
    } else {
      out.push({...node,text:node.text.slice(0,offset)});
      nodes[i] = {...node,text:node.text.slice(offset)};
      offset = 0;
      break;
    }
  }
  if (offset) throw Error("Content does not fit in gap");
  for (const n of gap) richAppend(out,n);
  for (; i<nodes.length; ++i) richAppend(out,nodes[i]);
  return out;
}

function richGuardStructure(schema,path,pos,from,to) {
  let dist = to-from, depth = pos.depth, after = pos.index+Number(from !== pos.at);
  while (dist && depth && after === (path[depth].parent.content?.length ?? 0)) {
    after = path[--depth].index+1;
    --dist;
  }
  let node = path[depth].parent.content?.[after];
  while (dist-- > 0) {
    if (!node || !schema.spec.nodes[node.type]?.content) throw Error("structure replace would overwrite content");
    node = node.content?.[0];
  }
}

// Strict JSON ReplaceStep. Unlike an insertion command this must not fit
// invalid input by dropping a wrapper or inventing an empty paragraph.
function richReplaceStep(session,{stepType,from,to,slice,structure,gapFrom,gapTo,insert}) {
  if (to < from) throw RangeError("Inverted replacement range");
  const a = [], b = [];
  const left = session.position(from,a);
  const right = session.position(to,b);
  const {openStart=0,openEnd=0,content=[]} = slice ?? {};
  const base = left.depth-openStart;
  if (!Array.isArray(content) || !Number.isInteger(openStart) || !Number.isInteger(openEnd) ||
      openStart < 0 || openEnd < 0 || base < 0 || base !== right.depth-openEnd ||
      (!content.length && (openStart || openEnd)))
    throw new RichFitError("Inconsistent open depths");
  const schema = richViewSchema(session);
  const around = stepType === "replaceAround";
  let middle = [], retained;
  let incoming = content.length ? JSON.parse(JSON.stringify(content)) : [];
  if (around) {
    if (!(from <= gapFrom && gapFrom <= gapTo && gapTo <= to) || !Number.isSafeInteger(insert) || insert < 0)
      throw RangeError("Invalid replacement gap");
    const path = [];
    const start = session.position(gapFrom), end = session.position(gapTo,path);
    if (start.parent !== end.parent) throw Error("Gap is not a flat range");
    if (structure) {
      richGuardStructure(schema,a,left,from,gapFrom);
      richGuardStructure(schema,path,end,gapTo,to);
    }
    const gap = richTextBlock(start.parent) ?
      richSlice({node:start.parent,from:start.start},gapFrom,gapTo) :
      (start.parent.content ?? []).slice(start.index,end.index);
    retained = new Set(gap);
    incoming = richInsertGap(session,incoming,insert+openStart,gap);
  } else if (structure) richGuardStructure(schema,a,left,from,to);
  for (let i=0; i<incoming.length; ++i)
    richAppend(middle,schema.normalize(incoming[i],i === 0 ? openStart : 0,i === incoming.length-1 ? openEnd : 0,retained));
  const inserted = middle.reduce((size,n) => size+richNodeSize(n,session.atomTypes),0)-openStart-openEnd;
  let shared = 0;
  while (shared < base && a[shared].index === b[shared].index) ++shared;

  // Cut one edge along the resolved position. A text offset is in UTF-16
  // units, whereas the positions on every enclosing level fall between nodes.
  function edge(path,{at,depth,child},pos,before) {
    const nodes = path[depth].parent.content ?? [], i = path[depth].index;
    const part = before ? nodes.slice(0,i) : nodes.slice(i);
    if (pos !== at) {
      const offset = pos-at;
      if (before) part.push({...child,text:child.text.slice(0,offset)});
      else part[0] = {...child,text:child.text.slice(offset)};
    }
    let out = part;
    for (let d=depth-1; d>=shared; --d) {
      const {parent,index} = path[d];
      const node = {...parent.content[index],content:out};
      out = before ? parent.content.slice(0,index).concat(node) : [node].concat(parent.content.slice(index+1));
    }
    return out;
  }
  function close(node,children) {
    schema.checkContent(node.type,children);
    const result = {...node,content:children};
    if (!children.length) delete result.content;
    return result;
  }
  // Like NSH's replace_three_way, the left node supplies the markup.
  // If both joins share a spine, validate it only after closing its far end.
  function join(l,r,depth,pending=0) {
    if (!depth) {
      if (!l.length || !r.length) return l.concat(r);
      if (l.at(-1).type !== "text" || r[0].type !== "text") return l.concat(r);
      const out = l.slice();
      richAppend(out,r[0]);
      return out.concat(r.slice(1));
    }
    const x = l.at(-1), y = r[0];
    if (!x || !y || !schema.spec.nodes[x.type]?.content || !schema.spec.nodes[y.type]?.content)
      throw Error("Invalid open slice");
    if (x.type !== y.type && !schema.nodes.some(type =>
        schema.fits(x.type,[{type}]) && schema.fits(y.type,[{type}])))
      throw new RichFitError("Cannot join "+y.type+" onto "+x.type);
    const open = r.length === 1 && pending > 0;
    const children = join(x.content ?? [],y.content ?? [],depth-1,open ? pending-1 : 0);
    return l.slice(0,-1).concat(open ? {...x,content:children} : close(x,children),r.slice(1));
  }
  const prefix = edge(a,left,from,true), suffix = edge(b,right,to,false);
  const start = left.depth-shared, end = right.depth-shared;
  if (middle.length) {
    for (let d=base; d>shared; --d) middle = [{...a[d].parent,content:middle}];
    middle = join(prefix,middle,start,end);
  } else middle = prefix;
  let doc = close(a[shared].parent,join(middle,suffix,end));
  for (let d=shared-1; d>=0; --d) {
    const {parent,index} = a[d], children = parent.content.slice();
    children[index] = doc;
    doc = {...parent,content:children};
  }
  const prepared = richIndex(doc,session);
  // StepMap with positive association. A replacement keeps its left edge,
  // while an insertion moves an endpoint at that position past the new text.
  const replace = (p,l,r,n) => p < l || p === l && l < r ? p : p < r ? l+n : p+n-(r-l);
  const map = p => {
    if (!around) return replace(p,from,to,inserted);
    if (p <= gapFrom) return replace(p,from,gapFrom,insert);
    return replace(p,gapTo,to,inserted-(gapTo-gapFrom)-insert)+from+insert-gapFrom;
  };
  const selection = richMapSelection(session.selection,prepared,map,
    p => p >= from && p < to && (!around || p < gapFrom || p >= gapTo));
  return {doc,prepared,selection};
}

function richMapSelection(selection,index,map,deleted) {
  const {rows,size} = index;
  const all = () => ({...richSelection(0,size),kind:"all",type:"all"});
  if (selection.type === "all" || !rows.length) return all();
  const anchor = map(selection.anchor);
  if (selection.type === "node" && !deleted(selection.anchor)) {
    const end = anchor+selection.to-selection.from;
    if (end <= size) return {...richSelection(anchor,end),kind:"node",type:"node"};
  }
  const head = selection.type === "node" ? anchor : map(selection.head);
  const i = richRowIndex(rows,head), row = rows[i];
  if (!row.atom && head >= row.from && head <= row.to) {
    const start = richRow(rows,anchor);
    return richSelection(!start.atom && anchor >= start.from && anchor <= start.to ? anchor : head,head);
  }
  const next = head <= row.from ? row : rows[i+1];
  const near = next ?? row;
  if (near.atom) return {...richSelection(near.from,near.to),kind:"node",type:"node"};
  return richSelection(next ? next.from : near.to);
}

// Fit inline text or a plain-text paste across ordinary textblocks. As in NSH's
// must_move_inline, keep the unselected last run as the gap. The common
// same-block typing path does not build paths, slices or JSON steps.
function richFitRange(session,a,b,from,to,text,multiline=false) {
  const first = [], last = [];
  const start = session.position(from,first), end = session.position(to,last);
  const usable = path => path.every(({parent}) =>
    !["table","tableRow","tableCell","tableHeader","details","detailsContent","detailsSummary"].includes(parent.type) &&
    !session.schema?.spec.nodes[parent.type]?.isolating);
  if (a.parent!==b.parent && (!usable(first) || !usable(last))) return null;
  let inserted = text?.length ?? 0;
  const slice = {content:[]};
  const step = {stepType:"replace",from,to};
  function wrap(path,d,base,content) {
    for (; d>base; --d) {
      const {type,attrs} = path[d].parent;
      content = [richContainer(type,content,attrs)];
    }
    return content;
  }
  let shared = 0;
  while (shared+1 < start.depth && shared+1 < end.depth &&
         first[shared+1].parent === last[shared+1].parent) ++shared;
  function boundary(path) {
    let d = path.length-1;
    while (d>shared && path[d].index === 0) --d;
    return d;
  }
  // NSH delete_range moves start-to-start selections outside both blocks.
  // When only the start is covered, keep the far side's wrapping instead
  // of leaving an empty first paragraph in the deleted container.
  const starts = !text && from === a.from;
  const both = starts && to === b.from;
  const prefix = starts && to < b.to && boundary(first) === shared;
  const all = starts && to === b.to && first.every(p => p.index === 0) &&
    last.every(p => p.parent === b.node || p.index+1 === p.parent.content?.length);
  if (all) {
    step.from = 0;
    step.to = session.index.size;
    step.slice = {content:[{type:"paragraph"}]};
  } else if (both || prefix) {
    const left = boundary(first), right = both ? boundary(last) : end.depth;
    step.from -= start.depth-left;
    step.to -= end.depth-right;
    if (left>shared) {
      slice.content = wrap(first,left,shared,[]);
      slice.openStart = left-shared;
      step.slice = slice;
    }
    if (right>shared) {
      slice.content.push(...wrap(last,right,shared,[]));
      slice.openEnd = right-shared;
      step.slice = slice;
    }
  } else {
    if (text) {
      const marks = session.storedMarks ?? richMarksAt(a,from,session,b,to);
      if (multiline) {
        const lines = text.split("\n");
        // A block boundary consumes two positions in the document.
        inserted += lines.length-1;
        slice.content = lines.map((line,i)=>richContainer(a.node.type,
          line ? [richTextNode(line,marks)] : [],i ? undefined : a.node.attrs));
        slice.openStart = slice.openEnd = 1;
      } else slice.content.push(richTextNode(text,marks));
      step.slice = slice;
    }
    let depth = 0;
    while (depth+1 < start.depth && depth+1 < end.depth &&
           first[depth+1].parent.type === last[depth+1].parent.type) ++depth;
    if (start.depth !== depth+1 || end.depth !== depth+1) {
      // A multiline slice already contains the first textblock.
      slice.content = wrap(first,start.depth-Number(multiline),depth,slice.content);
      slice.openStart = start.depth-depth;
      delete slice.openEnd;
      // Close exhausted containers. Reopen only the ancestors that still
      // own following siblings (e.g. the rest of a list).
      let d = end.depth-1, until = b.to+1;
      while (d>depth && last[d].index+1 === last[d].parent.content.length) { --d; ++until; }
      if (d>depth) {
        slice.content.push(...wrap(last,d,depth,[]));
        slice.openEnd = d-depth;
      }
      Object.assign(step,{stepType:"replaceAround",gapFrom:to,gapTo:b.to,insert:inserted,to:until,slice});
    }
  }
  let result;
  try { result = richReplaceStep(session,step); }
  catch (error) {
    // A schema can forbid joining the two parents. Leave the command
    // unapplied, just like other commands which cannot fit their content.
    if (error instanceof RichFitError) return null;
    throw error;
  }
  if (text !== undefined) result.selection = all || both || prefix ?
    richSelection(result.selection.from) : richSelection(from+inserted);
  result.steps = [step];
  return result;
}
