// nsh/base/plot. Mark registration belongs to the reactive owner. Keep
// row accessors independent of the viewport, pointer and drawing schedule.
import { context, computed, effect, untracked, signal, createView, cleanup, createText,
  createAnimatedValue, pixelRatio, keymap, reduceMotion, batch } from "nsh";
import { plotCanvas, prop, bindProp, insert, flattenStyle, cond, each, plotColor } from "nsh:rt";

const plots=context(null), tau=2*Math.PI;
const cover={position:"absolute",left:0,top:0,width:"100%",height:"100%"};
const clamp=(v,min=0,max=1)=>Math.min(max,Math.max(min,v));
const read=(f,d,i)=>typeof f==="function"?f(d,i):typeof f==="number"?f:d?.[f];
const number=v=>typeof v==="number" && Number.isFinite(v)?v:NaN;
function column(rows,f) {
  if (f==null) return;
  const values=new Float64Array(rows.length);
  for (let i=0;i<rows.length;i++) values[i]=number(read(f,rows[i],i));
  return values;
}
function texts(rows,f) {
  if (f==null) return;
  return rows.map((d,i)=>{
    const value=read(f,d,i);
    return value==null?undefined:String(value);
  });
}
function extent(domain,values) {
  if (!values) return domain;
  let lo=domain?.[0]??Infinity, hi=domain?.[1]??-Infinity;
  for (let i=0;i<values.length;i++) {
    const v=values[i];
    if (v<lo) lo=v;
    if (v>hi) hi=v;
  }
  if (hi>=lo) return [lo,hi];
}
function band(length,size,s={}) {
  const n=Math.max(length,s.bandCount??0), gap=clamp(s.paddingInner??0);
  const step=size/Math.max(1,n-gap+2*(s.paddingOuter??0));
  const width=Math.min(step*(1-gap),s.maxBandWidth??Infinity);
  const first=(size-step*(n-1))/2, reverse=!!s.reverse;
  return {n,width,step,center:i=>first+step*(reverse?n-1-i:i)};
}
function scale(s,len,size,domain,vertical,inset=[0,0]) {
  const type=s.type??"linear",reverse=!!s.reverse;
  if (type==="band") {
    const categories=s.domain && [...new Set(s.domain)];
    const b=band(categories?.length??len,size,s);
    return {...b,type,categories,reverse,groupPadding:s.groupPadding??0,tick:(x,i)=>b.center(i??x)};
  }
  if (type==="point") {
    const tick=(v,i)=>len<=1?size/2:size*(reverse?1-(i??v)/(len-1):(i??v)/(len-1));
    return {type,reverse,tick,n:len};
  }
  const [a,b]=s.domain??domain??[0,0],lo=Math.min(a,b),hi=Math.max(a,b);
  let start=inset[0],end=size-inset[1];
  if (vertical!==reverse) [start,end]=[end,start];
  const tick=v=>start+(end-start)*(hi===lo?0.5:(v-lo)/(hi-lo));
  return {type,lo,hi,start,end,tick,reverse};
}

function barGroups(data) {
  const positions=new Map(), stacks=new Map();
  let count=0;
  for (const [mark,m] of data) {
    if (mark.kind!=="bar") continue;
    let v=m.values,base=m.base;
    let slot;
    if (m.stack==null) slot=count++;
    else {
      const key=m.axis+"/"+m.stack;
      let pile=stacks.get(key);
      if (!pile) {
        pile={slot:count++,ends:base.slice()};
        stacks.set(key,pile);
      }
      slot=pile.slot;
      base=pile.ends.slice();
      v=v.map((x,i)=>Number.isFinite(x)?pile.ends[i]+=x:NaN);
    }
    positions.set(mark,{base,v,slot});
  }
  return {positions,count};
}
function project(p,size,marks) {
  const {width,height}=size,rows=p.rows(),props=p.props;
  const ys=props.yScale??{},y2s=props.y2Scale??{};
  const xs=props.xScale??{type:ys.type==="band"?"linear":"point"};
  const across=ys.type==="band" && xs.type!=="band";
  const data=new Map();
  for (const mark of marks) data.set(mark,mark.data());
  const {positions,count}=barGroups(data);
  const domains={};
  for (const [mark,m] of data) {
    if (!m.axis) continue;
    const axis=across && (mark.kind==="bar" || mark.kind==="rule")?"x":m.axis;
    const bar=positions.get(mark);
    domains[axis]=extent(extent(domains[axis],bar?.v??m.values),bar?.base??m.base);
  }
  const xValues=p.xValues();
  const x=scale(xs,rows.length,width,extent(null,xValues)??domains.x??[0,Math.max(0,rows.length-1)],false);
  const y=scale(ys,rows.length,height,domains.y,true);
  const y2=scale(y2s,rows.length,height,domains.y2,true);
  const bands=across?y:x;
  const groups=count && bands.type==="band"?band(count,bands.width,{paddingInner:count===1?0:bands.groupPadding}):null;
  return {width,height,x,y,y2,across,bands,groups,positions,xValues,rows,data};
}

function add(kind,props,prepare) {
  const p=plots();
  if (!p) throw Error(kind+" must be inside a Plot");
  const rows=computed(()=>props.data??p.rows());
  const mark={p,props,kind,rows,data:computed(()=>prepare(p,props,rows()))};
  p.marks.set([...p.marks.peek(),mark]);
  cleanup(()=>p.marks.set(p.marks.peek().filter(m=>m!==mark)));
  return mark;
}
function canvas(mark,paint) {
  return plotCanvas({
    get testID(){return mark.props.testID;},style:cover,pointerEvents:"none",
    draw(ctx,_,ops) {
      const s=mark.p.layout(),m=s?.data.get(mark);
      if (m) paint(ctx,m,s,ops);
    }
  });
}
export function Plot(props) {
  const root=createView(),size=signal(),marks=signal([]);
  const rows=computed(()=>props.data??[]);
  const p={size,marks,rows,props,xValues:computed(()=>column(rows(),props.x)),hover:signal(null)};
  p.layout=computed(()=>size() && project(p,size(),marks()));
  for (const k of ["style","testID","focusStyle","accessibilityLabel","accessibilityValue"]) {
    if (k in props) bindProp(root,k,()=>props[k]);
  }
  bindProp(root,"class",()=>props.class??props.className);
  prop(root,"role","image");
  prop(root,"accessible",true);
  prop(root,"onLayout",e=>{
    const next=e.bounds.size, last=size.peek();
    if (next.width>0 && next.height>0 && (last?.width!==next.width || last?.height!==next.height)) size.set(next);
  });
  insert(root,plots.Provider({value:p,get children(){return props.children;}}));
  return root;
}

function colorString(rgba) {
  return "#"+rgba.map(v=>Math.round(clamp(v)*255).toString(16).padStart(2,"0")).join("");
}
function classColor(token) {
  const m=/^(\[[^\]]+\]|[a-z-]+)(?:\/(\d+))?$/.exec(token);
  if (!m) return;
  const color=m[1].startsWith("[")?m[1].slice(1,-1):m[1];
  if (!m[2]) return color;
  const rgba=plotColor(color);
  if (!rgba) return;
  rgba[3]*=+m[2]/100;
  return colorString(rgba);
}
function paintStyle(cls,style) {
  const out={};
  if (cls) for (const name of cls.split(/\s+/)) {
    const dash=name.indexOf("-");
    if (dash<0) continue;
    const key=name.slice(0,dash),v=name.slice(dash+1);
    if (key==="stroke" && Number.isFinite(+v)) out.strokeWidth=+v;
    else if (key==="opacity") out.opacity=(+v)/100;
    else if (name.startsWith("bg-linear-to-")) out.direction=name.slice(13);
    else if (["stroke","fill","text","bg","from","to","via"].includes(key)) {
      const val=classColor(v);
      if (val!=null) out[key==="bg"?"backgroundColor":key==="text"?"color":key]=val;
    }
  }
  return Object.assign(out,flattenStyle(style));
}
function paintOf(mark) {
  const root=mark.p.props,p=mark.props;
  const parent=paintStyle(root.class??root.className,root.style);
  delete parent.opacity;
  return Object.assign(parent,paintStyle(p.class??p.className,p.style));
}
function background(ctx,bg,x,y,w,h) {
  if (bg.direction && bg.from && bg.to) {
    const d=bg.direction,l=d.includes("l"),r=d.includes("r"),t=d.includes("t"),b=d.includes("b");
    const g=ctx.createLinearGradient(x+(l?w:0),y+(t?h:0),x+(r?w:0),y+(b?h:0));
    g.addColorStop(0,bg.from);
    if (bg.via) g.addColorStop(.5,bg.via);
    g.addColorStop(1,bg.to);
    return g;
  }
  return bg.backgroundColor;
}
function resolve(value,fallback,color,style) {
  const token=value??fallback;
  if (token==="none") return;
  return token==="current" || token==="currentColor" ? color??style.color??"#000" : token;
}
function stroke(ctx,style,color,initial="current") {
  const paint=resolve(style.stroke,initial,color,style);
  if (paint==null || style.strokeWidth===0) return;
  ctx.strokeStyle=paint;
  ctx.lineWidth=style.strokeWidth??1;
  if (style.strokeDasharray) ctx.setLineDash(String(style.strokeDasharray).split(/[\s,]+/).map(Number));
  if (style.strokeLinecap) ctx.lineCap=style.strokeLinecap;
  if (style.strokeLinejoin) ctx.lineJoin=style.strokeLinejoin;
  ctx.stroke();
}
function fill(ctx,style,color,bg,rect) {
  const paint=bg && background(ctx,bg,...rect);
  if (paint!=null) {
    ctx.save();
    if (bg.opacity!=null) ctx.globalAlpha=bg.opacity;
    ctx.fillStyle=paint;
    ctx.fill();
    ctx.restore();
  }
  const ink=resolve(style.fill,paint==null?"current":"none",color,style);
  if (ink!=null) {ctx.fillStyle=ink;ctx.fill();}
}
function ordinal(scale,keys) {
  if (!keys || scale?.type!=="ordinal" || !scale.range?.length) return;
  const domain=new Map();
  for (const key of scale.domain??keys) if (key!=null && !domain.has(key)) domain.set(key,domain.size);
  return keys.map(key=>domain.has(key)?scale.range[domain.get(key)%scale.range.length]:scale.unknown);
}
function colors(p,props,rows) {
  return ordinal(p.props.colorScale,texts(rows,props.color));
}
function rounded(ctx,x,y,w,h,r) {
  if (!r) ctx.rect(x,y,w,h);
  else ctx.roundRect(x,y,w,h,typeof r==="object" && !Array.isArray(r)?
    [r.topLeft??0,r.topRight??0,r.bottomRight??0,r.bottomLeft??0]:r);
}
function series(props,area) {
  const mark=add(area?"area":"line",props,(p,q,rows)=>({
    axis:q.scale??"y", values:column(rows,(area?q.y1:q.y)??p.props.y),
    base:area?column(rows,q.y0):undefined, xs:q.data!=null?column(rows,q.x):p.xValues(),
    color:colors(p,q,rows)?.find(v=>v!=null)
  }));
  mark.points=computed(()=>{
    const s=mark.p.layout(),m=s?.data.get(mark);
    if (!m?.values) return;
    const result=new Float32Array(m.values.length*3),y=s[m.axis];
    let n=0,top=Infinity,bottom=-Infinity,left=Infinity,right=-Infinity;
    for (let i=0;i<m.values.length;i++) {
      const raw=m.xs?.[i]??i, x=Number.isFinite(raw) || s.x.type!=="linear"?s.x.tick(raw,i):NaN;
      const v=m.values[i],lo=m.base?.[i];
      if (!(Number.isFinite(x)&&Number.isFinite(v)) || (m.base && !Number.isFinite(lo))) continue;
      const a=y.tick(v,i),b=m.base?y.tick(lo,i):(y.start??s.height);
      result[n++]=x;result[n++]=a;result[n++]=b;
      if (area) {
        left=Math.min(left,x);right=Math.max(right,x);
        top=Math.min(top,a,b);bottom=Math.max(bottom,a,b);
      }
    }
    if (n) return {samples:n===result.length?result:result.slice(0,n),bounds:[left,top,right-left,bottom-top]};
  });
  return canvas(mark,(ctx,m,s,ops)=>{
    const points=mark.points();
    if (!points) return;
    const style=paintOf(mark),curve=props.curve==="linear"?1:props.curve==="stepAfter"?2:0;
    ctx.beginPath();
    ops.plotTrace(points.samples.buffer,curve,area,pixelRatio());
    if (area) {
      const bg=paintStyle(props.backgroundClass,props.backgroundStyle);
      fill(ctx,style,m.color,bg,points.bounds);
      if (!style.stroke || style.stroke==="none") return;
      ctx.beginPath();
      ops.plotTrace(points.samples.buffer,curve,false,pixelRatio());
    }
    stroke(ctx,style,m.color);
  });
}
export function Line(props) {return series(props,false);}
export function Area(props) {return series(props,true);}

function barData(p,q,rows) {
  return {axis:q.scale??"y",values:column(rows,q.value??p.props.y)??new Float64Array(),
    base:column(rows,q.base??0),stack:q.stack,colors:colors(p,q,rows)};
}
function barRect(s,mark,i) {
  const data=s.positions.get(mark),m=s.data.get(mark);
  if (!s.groups || !Number.isFinite(data.v[i]) || !Number.isFinite(data.base[i])) return;
  const axis=s.across?s.x:s[m.axis],b=s.bands.center(i)-s.bands.width/2+s.groups.center(data.slot);
  const v=axis.tick(data.v[i]),a=axis.tick(data.base[i]),w=s.groups.width;
  return s.across?[Math.min(a,v),b-w/2,Math.abs(a-v),w]:[b-w/2,Math.min(a,v),w,Math.abs(a-v)];
}
export function Bar(props) {
  const mark=add("bar",props,barData);
  return canvas(mark,(ctx,m,s)=>{
    const style=paintOf(mark),bg=paintStyle(props.backgroundClass,props.backgroundStyle);
    for (let i=0;i<m.values.length;i++) {
      const rect=barRect(s,mark,i);
      if (!rect) continue;
      ctx.beginPath();
      rounded(ctx,...rect,props.cornerRadii);
      fill(ctx,style,m.colors?.[i],bg,rect);
      stroke(ctx,style,m.colors?.[i],"none");
    }
  });
}
