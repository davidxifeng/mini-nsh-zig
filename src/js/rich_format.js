// Formatting steps preserve all positions. The draft owns the changed
// paths and shares untouched rows with the transaction's starting document.
function richMarkAllowed(schema,parent,type) {
  const allowed = schema.spec.nodes[parent.type]?.marks;
  if (allowed == null) return richTextBlock(parent);
  if (allowed === "_") return true;
  const groups = schema.spec.marks[type].group?.split(/\s+/);
  return allowed.split(/\s+/).some(name=>name===type || groups?.includes(name));
}
function richMarkSet(schema,node,mark,remove) {
  const marks = node.marks ?? [], rank = type=>schema.marks.indexOf(type);
  function excludes(a,b) {
    const {excludes} = schema.spec.marks[a];
    if (excludes == null) return a===b;
    if (excludes==="_") return true;
    return excludes.split(/\s+/).includes(b);
  }
  const next = [];
  let added = false;
  for (const old of marks) {
    if (remove) {
      if (old.type!==mark.type || JSON.stringify(old.attrs)!==JSON.stringify(mark.attrs)) next.push(old);
      continue;
    }
    if (excludes(mark.type,old.type)) continue;
    if (excludes(old.type,mark.type)) return node;
    if (!added && rank(old.type)>rank(mark.type)) { next.push(mark); added=true; }
    next.push(old);
  }
  if (!remove && !added) next.push(mark);
  const result = {...node,marks:next};
  if (!next.length) delete result.marks;
  return result;
}

function richFormatStep(session,step) {
  const schema = richViewSchema(session);
  const {stepType:type,from,to,pos,attr} = step;
  const remove = type==="removeMark" || type==="removeNodeMark";
  const attribute = type==="attr" || type==="docAttr";
  const mark = attribute ? null : schema.normalize(step.mark,0,0,null,true);
  if (type==="addMark" || type==="removeMark") {
    const {rows,size} = session.index;
    if (!Number.isSafeInteger(from) || !Number.isSafeInteger(to) || from<0 || to<from || to>size)
      throw RangeError("Invalid mark range");
    const changes = new Map();
    for (let i=richRowIndex(rows,from); i<rows.length && rows[i].from<to; ++i) {
      const row = rows[i];
      if (row.atom || row.to<=from || !remove && !richMarkAllowed(schema,row.node,mark.type)) continue;
      const content = richSlice(row,row.from,from);
      richSlice(row,from,to,content,n=>richMarkSet(schema,n,mark,remove));
      richSlice(row,to,row.to,content);
      changes.set(row.node,{...row.node,content});
    }
    const doc = changes.size ? richRewrite(session._doc,changes) : {...session._doc};
    return {doc,inverse:{stepType:remove ? "addMark" : "removeMark",from,to,mark}};
  }

  const path = [];
  const document = type==="docAttr";
  const node = document ? session._doc : session.position(pos,path).child;
  if (!node || node.type==="text") throw Error("Expected a non-text node at "+pos);
  let updated, inverse;
  if (attribute) {
    if (typeof attr!=="string") throw Error("Missing attribute name");
    const declared = Object.hasOwn(schema.spec.nodes[node.type].attrs ?? {},attr);
    updated = declared ? {...node,attrs:{...node.attrs,[attr]:step.value ?? null}} : {...node};
    inverse = {...step,value:node.attrs?.[attr] ?? null};
  } else {
    if (!remove && !richMarkAllowed(schema,path.at(-1).parent,mark.type)) throw Error("Mark not allowed here");
    updated = richMarkSet(schema,node,mark,remove);
    const lost = node.marks?.find(old=>!updated.marks?.includes(old));
    inverse = {stepType:lost ? "addNodeMark" : "removeNodeMark",pos,mark:lost ?? mark};
  }
  for (let i=path.length-1; i>=0; --i) {
    const {parent,index} = path[i], content = parent.content.slice();
    content[index] = updated;
    updated = {...parent,content};
  }
  return {doc:updated,inverse};
}
