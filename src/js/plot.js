// nsh/base/plot. Mark registration belongs to the reactive owner. Keep
// row accessors independent of the viewport, pointer and drawing schedule.
import { context, computed, effect, untracked, signal, createView, cleanup, createText,
  createAnimatedValue, pixelRatio, keymap, reduceMotion, batch } from "nsh";
import { plotCanvas, child, prop, bindProp, insert, flattenStyle, cond, each, plotColor, plotSector, plotFlows, plotTiles, plotShades } from "nsh:rt";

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
    const axis=across && (mark.kind==="bar" || mark.kind==="rule" || mark.kind==="dot")?"x":m.axis;
    const bar=positions.get(mark);
    domains[axis]=extent(extent(domains[axis],bar?.v??m.values),bar?.base??m.base);
  }
  const xValues=p.xValues();
  const x=scale(categories(xs,data,"columns"),rows.length,width,extent(null,xValues)??domains.x??[0,Math.max(0,rows.length-1)],false);
  const inset=[0,0];
  for (const mark of marks) if (mark.inset) {
    const [a,b]=mark.inset();
    inset[0]=Math.max(inset[0],a);inset[1]=Math.max(inset[1],b);
  }
  const auto=props.alignTicks!==false && !ys.domain && !y2s.domain && (ys.type??"linear")==="linear";
  const aligned=auto && alignTicks(domains.y,domains.y2,clamp(Math.floor((height-inset[0]-inset[1])/32),2,10));
  const y=scale(categories(ys,data,"lines"),rows.length,height,aligned?aligned.a:domains.y,true,inset);
  const y2=scale(y2s,rows.length,height,aligned?aligned.b:domains.y2,true,inset);
  if (aligned) {y.interval=aligned.sa;y2.interval=aligned.sb;}
  const bands=across?y:x;
  const groups=count && bands.type==="band"?band(count,bands.width,{paddingInner:count===1?0:bands.groupPadding}):null;
  return {width,height,x,y,y2,across,bands,groups,positions,xValues,rows,data};
}

function add(kind,props,prepare) {
  const p=plots();
  if (!p) throw Error(kind+" must be inside a Plot");
  const rows=computed(()=>props.data??p.rows());
  const mark={p,props,kind,rows,data:computed(()=>prepare(p,props,rows()))};
  return mark;
}
// Publish a mark only after its geometry, hit and inset providers exist.
// Conditional children can join an already sized plot.
function register(mark) {
  const {p}=mark;
  p.marks.set([...p.marks.peek(),mark]);
  cleanup(()=>p.marks.set(p.marks.peek().filter(m=>m!==mark)));
}
function canvas(mark,paint) {
  register(mark);
  const node = plotCanvas({
    style:cover,pointerEvents:"none",
    onLayout(e) { mark.props.onLayout?.(e); },
    draw(ctx,_,ops) {
      const s=mark.p.layout(),m=s?.data.get(mark);
      if (m) paint(ctx,m,s,ops);
    }
  });
  hostAttributes(node,mark.props,["onLayout"]);
  return node;
}
export function Plot(props) {
  const root=createView(),size=signal(),marks=signal([]);
  const rows=computed(()=>props.data??[]);
  const p={size,marks,rows,props,xValues:computed(()=>column(rows(),props.x)),hover:signal(null)};
  p.appear=appear(p);
  p.layout=computed(()=>size() && project(p,size(),marks()));
  hostAttributes(root,props,["onLayout","onMouseMove","onMouseLeave","onAccessibilityAction"]);
  forward(root,props,"style");
  forwardClasses(root,props);
  if (!("role" in props)) prop(root,"role","image");
  if (!("accessible" in props)) prop(root,"accessible",true);
  prop(root,"onLayout",e=>{
    const next=e.bounds.size, last=size.peek();
    if (next.width>0 && next.height>0 && (last?.width!==next.width || last?.height!==next.height)) size.set(next);
    props.onLayout?.(e);
  });
  child(root,()=>plots.Provider({value:p,get children(){return props.children;}}));
  installHover(p,root);
  return root;
}

function colorString(rgba) {
  return "#"+rgba.map(v=>Math.round(clamp(v)*255).toString(16).padStart(2,"0")).join("");
}
function classColor(token) {
  const m=/^(\[[^\]]+\]|[a-z-]+)(?:\/(\d+))?$/.exec(token);
  if (!m) return;
  const color=m[1].startsWith("[")?m[1].slice(1,-1):m[1];
  if (!m[2]) return /^#[0-9a-f]{6}$/i.test(color)?color+"ff":color;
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
    const cx=x+w/2,cy=y+h/2,dx=(+r-+l)*w/2,dy=(+b-+t)*h/2;
    const g=ctx.createLinearGradient(cx-dx,cy-dy,cx+dx,cy+dy);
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
  const drawing=canvas(mark,(ctx,m,s,ops)=>{
    const points=mark.points();
    if (!points) return;
    const style=paintOf(mark),curve=props.curve==="linear"?1:props.curve==="stepAfter"?2:0;
    ctx.beginPath();
    const progress=growth(mark,0,1);
    if (progress) {
      const lead=s.x.reverse?s.width+8:-8;
      const edge=s.x.reverse?progress.mul(-s.width).add(s.width):progress.mul(s.width);
      ctx.moveTo(lead,-8);ctx.lineTo(edge,-8);ctx.lineTo(edge,s.height+8);
      ctx.lineTo(lead,s.height+8);ctx.closePath();ctx.clip();ctx.beginPath();
    }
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
  if (area || !("dot" in props)) return drawing;
  return pointDots(props,drawing,()=>{
    const values=mark.points()?.samples;
    if (!values) return [];
    return Array.from({length:values.length/3},(_,i)=>[values[i*3],values[i*3+1]]);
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
  const opacity=rowOpacity(mark);
  const drawing=canvas(mark,(ctx,m,s)=>{
    const style=paintOf(mark),bg=paintStyle(props.backgroundClass,props.backgroundStyle);
    for (let i=0;i<m.values.length;i++) {
      const rect=barRect(s,mark,i);
      if (!rect) continue;
      ctx.beginPath();
      if (opacity) ctx.globalAlpha=opacity(i);
      const q=growth(mark,i,m.values.length);
      if (q) {
        const data=s.positions.get(mark),axis=s.across?s.x:s[m.axis],v=axis.tick(data.v[i]),a=axis.tick(data.base[i]);
        const length=s.across?2:3,at=s.across?0:1;
        rect[length]=q.mul(rect[length]);
        if (v<a) rect[at]=q.mul(v-a).add(a);
      }
      rounded(ctx,...rect,props.cornerRadii);
      fill(ctx,style,m.colors?.[i],bg,rect);
      stroke(ctx,style,m.colors?.[i],"none");
    }
  });
  return labels(mark,drawing,barLabels);
}

function radius(value,half) {
  return typeof value==="string" && value.endsWith("%")?parseFloat(value)*half/100:Number(value);
}
function ring(props,s) {
  const x=s.width/2,y=s.height/2,half=Math.min(x,y);
  return {x,y,inner:radius(props.innerRadius??0,half),outer:radius(props.outerRadius??half,half)};
}
function sectors(p,props,rows,pie) {
  const start=props.startAngle??0,end=props.endAngle??tau;
  if (!pie) return {slices:[{start,end,i:0}]};
  const values=column(rows,props.value??p.props.y),slices=[];
  if (!values) return {slices};
  let sum=0,angle=start;
  for (const v of values) if (v>0) sum+=v;
  for (let i=0;i<values.length;i++) {
    if (!(values[i]>0)) continue;
    const from=angle;
    angle+=values[i]/sum*(end-start);
    slices.push({start:from,end:angle,i});
  }
  return {slices,colors:colors(p,props,rows)};
}
function polarHit(mark,s,x,y) {
  const {x:cx,y:cy,inner,outer}=ring(mark.props,s);
  const d=Math.hypot(x-cx,y-cy);
  if (d<inner || d>outer) return null;
  const first=Math.min(mark.props.startAngle??0,mark.props.endAngle??tau);
  const theta=first+((Math.atan2(y-cy,x-cx)+Math.PI/2-first)%tau+tau)%tau;
  return s.data.get(mark)?.slices.find(v=>theta>=Math.min(v.start,v.end) && theta<Math.max(v.start,v.end))?.i??null;
}
const sectorTimes=Array.from({length:65},(_,i)=>i/64);
function drawSector(ctx,r,from,to,props,lift,t) {
  const data=new Float64Array([...from,...to,props.padAngle??0,props.cornerRadius??0]);
  const frames=new Float32Array(t?65*30:30);
  const count=plotSector(data.buffer,frames.buffer);
  if (!count) return false;
  function sample(offset,k=0) {
    const first=frames[offset]+k;
    if (t) {
      for (let i=offset+30;i<frames.length;i+=30) {
        if (frames[i]!==frames[offset]) {
          const values=sectorTimes.map((_,j)=>frames[30*j+offset]+k);
          return t.interpolate({inputRange:sectorTimes,outputRange:values});
        }
      }
    }
    return first;
  }
  // The lift extends the rim along its radius and carries its two
  // tangent corners. A stationary argument stays a literal in Canvas.
  ctx.beginPath();
  for (const i of count===6?[0,1,2,3,4,5]:[1,4]) {
    const j=5*i;
    let x=sample(j,r.x),y=sample(j+1,r.y),radius=sample(j+2);
    if (lift && i===1) radius=lift.add(radius);
    if (lift && (i===0 || i===2)) {
      const k=j+frames.length-30,dist=Math.hypot(frames[k],frames[k+1]);
      if (dist) {
        x=lift.mul(frames[k]/dist).add(x);
        y=lift.mul(frames[k+1]/dist).add(y);
      }
    }
    ctx.arc(x,y,radius,sample(j+3),sample(j+4),i===4);
  }
  ctx.closePath();
  return true;
}
function partClass(spec,d,i) { return typeof spec==="function"?spec(d,i):spec; }

function movePoses(p,next) {
  const moving=signal(null);
  const progress=createAnimatedValue(1);
  let last,serial=0,live=true;
  cleanup(()=>{live=false;});
  effect(()=>{
    const to=next();
    if (!to) return;
    const motion=p.props.motion?.update,from=last;
    last=to;
    const id=++serial;
    if (!from || !motion?.duration || reduceMotion() || from.width!==to.width || from.height!==to.height) {
      moving.set(null);return;
    }
    function go(previous) {
      if (!live || serial!==id) return;
      moving.set({previous,to});
      progress.set(0);
      progress.timing(1,motion).then(({finished})=>{
        if (live && serial===id && finished) moving.set(null);
      });
    }
    const before=moving.peek();
    if (!before) go(from.poses);
    else progress.stop().then(({value})=>{
      if (!live || serial!==id) return;
      const mid=new Map();
      for (const [i,b] of before.to.poses) {
        const a=before.previous.get(i)??b;
        mid.set(i,b.map((x,j)=>a[j]+(x-a[j])*value));
      }
      go(mid);
    });
  });
  return {moving,progress};
}
function radial(props,pie) {
  const mark=add(pie?"pie":"arc",props,(p,q,rows)=>sectors(p,q,rows,pie));
  if (pie) {
    mark.hit=(s,x,y)=>polarHit(mark,s,x,y);
    mark.center=(s,i)=>{
      const v=s.data.get(mark).slices.find(v=>v.i===i);
      if (!v) return;
      const r=ring(props,s),a=(v.start+v.end)/2,d=(r.inner+r.outer)/2;
      return [r.x+Math.sin(a)*d,r.y-Math.cos(a)*d];
    };
  }
  const p=mark.p;
  const next=computed(()=>{
    const s=p.layout(),m=s?.data.get(mark);
    if (!m) return;
    const r=ring(props,s);
    const poses=new Map();
    for (const v of m.slices) poses.set(v.i,[v.start,v.end,r.inner,r.outer]);
    return {width:s.width,height:s.height,poses};
  });
  const {moving,progress}=movePoses(p,next);
  const hovered=createAnimatedValue(-1);
  if (pie) effect(()=>hovered.set(p.hover()??-1));
  const drawing=canvas(mark,(ctx,m,s)=>{
    const style=paintOf(mark),r=ring(props,s),anim=moving(),poses=next().poses;
    const sweep=growth(mark,0,1),zero=props.startAngle??0;
    for (const [i,to] of poses) {
      const from=sweep?[zero,zero,to[2],to[3]]:anim?.previous.get(i)??to;
      let lift,paint=style;
      if (pie) {
        const cls=partClass(props.sliceClass,s.rows[i],i);
        paint={...style,...paintStyle(cls,props.sliceStyle)};
        if (props.hoverLift) lift=hovered.interpolate({inputRange:[i-1,i,i+1],outputRange:[0,props.hoverLift,0],extrapolate:"clamp"});
        if (props.hoverDim) ctx.globalAlpha=hoverAlpha(hovered,i,1-props.hoverDim);
      }
      if (!drawSector(ctx,r,from,to,props,lift,from===to?null:sweep??progress)) continue;
      fill(ctx,paint,m.colors?.[i]);
      stroke(ctx,paint,m.colors?.[i],"none");
    }
  });
  return pie?labels(mark,drawing,pieLabels):drawing;
}
function hoverAlpha(hovered,i,other) {
  const inputRange=i>1?[-1,0,i-1,i,i+1]:i===1?[-1,0,1,2]:[-1,0,1];
  return hovered.interpolate({inputRange,outputRange:inputRange.map(v=>v<0 || v===i?1:other),extrapolate:"clamp"});
}
export function Arc(props) {return radial(props,false);}
export function Pie(props) {return radial(props,true);}

// Binary search for the first occurrence of the nearest coordinate.
// Already ordered series need no sort. In a tie the earlier row wins.
function places(n,at) {
  const ids=[], positions=new Float64Array(n);
  let sorted=true,prev=-Infinity;
  for (let i=0;i<n;i++) {
    const x=positions[i]=at(i);
    if (!Number.isFinite(x)) continue;
    if (x<prev) sorted=false;
    ids.push(i);
    prev=x;
  }
  if (!sorted) ids.sort((a,b)=>positions[a]-positions[b] || a-b);
  let count=0;
  for (const i of ids) if (!count || positions[ids[count-1]]!==positions[i]) ids[count++]=i;
  ids.length=count;
  return {positions,nearest(x) {
    if (!count) return null;
    let a=0,b=count;
    while (a<b) {
      const mid=(a+b)>>>1;
      if (positions[ids[mid]]<x) a=mid+1;
      else b=mid;
    }
    if (a===0) return ids[0];
    if (a===count) return ids[count-1];
    const i=ids[a-1],j=ids[a],diff=x-positions[i]-(positions[j]-x);
    return diff===0?Math.min(i,j):diff<0?i:j;
  }};
}
const anchor={position:"absolute",left:0,top:0,pointerEvents:"none"};
function atSize(node,changed) {
  prop(node,"onLayout",e=>changed(e.bounds.size));
}
function installHover(p,root) {
  const q=p.props, active=()=>q.interactive!==false;
  const hitMarks=computed(()=>p.marks().filter(mark=>mark.hit).reverse());
  const nearest=computed(()=>{
    const s=p.layout();
    if (!s || !active() || hitMarks().length) return;
    return places(s.rows.length,i=>s.across?s.y.tick(i,i):s.x.tick(s.xValues?.[i]??i,i));
  });
  const grid=computed(()=>hitMarks().find(m=>m.grid));
  const pointer=signal(null),focused=signal(false);
  function select(i,pt) {
    const changed=p.hover.peek()!==i;
    batch(()=>{
      pointer.set(pt);
      if (!changed) return;
      p.hover.set(i);
      q.onHoverChange?.({index:i});
    });
  }
  function center(s,i) {
    if (i==null) return;
    if (hitMarks().length) {
      for (const mark of hitMarks()) {
        const at=mark.center?.(s,i);
        if (at) return at;
      }
      return;
    }
    const at=nearest().positions[i];
    if (Number.isFinite(at)) return s.across?[s.width/2,at]:[at,s.height/2];
  }
  function arrow(dir,edge=false,vertical=false) {
    const cells=grid();
    if (cells) return select(cells.grid(p.hover.peek(),dir,edge,vertical),null);
    step(dir,edge,true);
  }
  function step(dir,edge=false,keyboard=false) {
    const s=p.layout();
    if (!active() || !s) return;
    if (keyboard && !hitMarks().length && !s.across && s.x.reverse && !edge) dir=-dir;
    const from=p.hover.peek(),n=s.rows.length;
    let i=(edge?null:from)??(dir>0?-1:n);
    for (i+=dir;i>=0 && i<n;i+=dir) if (center(s,i)) return select(i,null);
    if (!center(s,from)) {
      for (let j=dir>0?n-1:0;j>=0 && j<n;j-=dir) if (center(s,j)) return select(j,null);
      select(null,null);
    }
  }
  prop(root,"onMouseMove",e=>{
    q.onMouseMove?.(e);
    if (!active() || e.pressedButton!=null) return;
    const {x,y}=e.position,s=p.layout();
    if (!s) return;
    let index=null;
    if (hitMarks().length) {
      for (const mark of hitMarks()) {
        index=mark.hit(s,x,y);
        if (index!=null) break;
      }
    } else index=nearest().nearest(s.across?y:x);
    select(index,e.position);
  });
  prop(root,"onMouseLeave",e=>{ select(null,null); q.onMouseLeave?.(e); });
  if (!active()) {
    forward(root,q,"onAccessibilityAction");
    return;
  }
  if (!("focusable" in q)) bindProp(root,"focusable",active);
  prop(root,"onFocus",()=>focused.set(true));
  prop(root,"onBlur",()=>{focused.set(false);if (!pointer.peek()) select(null,null);});
  if (!("accessibilityActions" in q)) prop(root,"accessibilityActions",[{name:"increment"},{name:"decrement"}]);
  prop(root,"onAccessibilityAction",e=>{
    if (e.actionName==="increment") step(1);
    if (e.actionName==="decrement") step(-1);
    q.onAccessibilityAction?.(e);
  });
  cond(root,()=>focused() && active(),()=>{
    keymap.bind({left:()=>arrow(-1),right:()=>arrow(1),
      home:()=>arrow(1,true),end:()=>arrow(-1,true)},{repeat:true});
    cond(root,grid,()=>{
      keymap.bind({up:()=>arrow(-1,false,true),down:()=>arrow(1,false,true)},{repeat:true});
    },null,true);
    cond(root,()=>p.hover()!=null,()=>{keymap.bind("escape",()=>select(null,null));},null,true);
  },null,true);
  if (!["dotClass","dotStyle","crossLineClass","crossLineStyle","tooltipContent"].some(k=>k in q) &&
      !p.marks.peek().some(m=>m.props.hoverDotClass||m.props.hoverDotStyle)) return;

  const fade=createAnimatedValue(0),x=createAnimatedValue(0),y=createAnimatedValue(0);
  const point=computed(()=>{
    const s=p.layout(),i=p.hover();
    if (!s || i==null) return;
    const at=center(s,i),pt=pointer();
    if (!at) return;
    return [pt && (s.across || hitMarks().length)?pt.x:at[0],pt && !s.across?pt.y:at[1]];
  });
  let shown=false;
  function move(v,to,glide) {
    if (glide && q.motion?.pointer && !reduceMotion()) v.spring(to,q.motion.pointer);
    else v.set(to);
  }
  effect(()=>{
    const at=point();
    if (at) {
      const glide=shown && !pointer();
      move(x,at[0],glide);
      move(y,at[1],glide);
    }
    if (!!at===shown) return;
    shown=!!at;
    const motion=shown?q.motion?.enter:q.motion?.exit;
    if (motion?.duration && !reduceMotion()) fade.timing(+shown,motion);
    else fade.set(+shown);
  });
  if ("crossLineClass" in q || "crossLineStyle" in q) {
    const box=createView(),line=createView();
    bindProp(box,"style",()=>{
      const s=p.layout(),w=s?.bands.width??0;
      return {...anchor,opacity:fade,alignItems:"center",justifyContent:"center",...(s?.across?
        {height:w,width:"100%",transform:[{translateY:y.sub(w/2)}]}:
        {width:w,height:"100%",transform:[{translateX:x.sub(w/2)}]})};
    });
    bindProp(line,"class",()=>q.crossLineClass);
    bindProp(line,"style",()=>({...flattenStyle(q.crossLineStyle),[p.layout()?.across?"width":"height"]:"100%"}));
    insert(box,line);
    insert(root,box);
  }
  each(root,()=>p.marks().filter(m=>(m.points || m.kind==="dot" || m.kind==="radial") && (q.dotClass || q.dotStyle || m.props.hoverDotClass || m.props.hoverDotStyle)),m=>m,m=>{
    const box=createView(),dot=createView(),dx=createAnimatedValue(0),dy=createAnimatedValue(0);
    const index=computed(()=>{
      const a=m.points?.()?.samples;
      return a && places(a.length/3,i=>a[3*i]);
    });
    let w=0,h=0;
    function position() {
      const at=point();
      if (!at) return;
      const a=m.points?.()?.samples;
      const j=a?3*index().nearest(at[0]):0;
      const pos=a?[a[j],a[j+1]]:m.center(p.layout(),p.hover());
      if (!pos) return;
      const glide=!pointer() && !!q.motion?.pointer;
      move(dx,pos[0]-w/2,glide);
      move(dy,pos[1]-h/2,glide);
    }
    effect(position);
    atSize(box,size=>{w=size.width;h=size.height;position();});
    prop(box,"style",{...anchor,opacity:fade,transform:[{translateX:dx},{translateY:dy}]});
    bindProp(dot,"class",()=>m.props.hoverDotClass??q.dotClass);
    bindProp(dot,"style",()=>m.props.hoverDotStyle??q.dotStyle);
    insert(box,dot);
    return box;
  });
  if ("tooltipContent" in q) {
    const outer=createView(),inner=createView(),width=signal(0),height=signal(0);
    const tx=createAnimatedValue(0),ty=createAnimatedValue(0);
    const right=computed(()=>q.tooltipPlacement==="pointer" && point()?.[0]>p.size()?.width/2);
    const above=computed(()=>q.tooltipPlacement==="pointer" && point()?.[1]>p.size()?.height/2);
    const left=()=>q.tooltipPlacement==="pointer"?(right()?-width()-(q.tooltipOffset??0):q.tooltipOffset??0):0;
    const top=()=>above()?-height()-(q.tooltipOffset??0):q.tooltipOffset??0;
    effect(()=>{
      const at=point(),s=p.size();
      if (!at || !s) return;
      const pointer=q.tooltipPlacement==="pointer";
      tx.set(clamp(at[0]-(pointer?0:width()/2)+left(),0,s.width-width())-left());
      ty.set(clamp((pointer?at[1]:0)+top(),0,s.height-height())-top());
    });
    prop(outer,"style",{...anchor,width:0,height:0,opacity:fade,transform:[{translateX:tx},{translateY:ty}]});
    bindProp(inner,"style",()=>({...anchor,left:left(),top:top()}));
    atSize(inner,size=>{width.set(size.width);height.set(size.height);});
    const content=createView();
    insert(content,q.tooltipContent);
    insert(inner,content);
    insert(outer,inner);
    insert(root,outer);
  }
}

function layer() {
  const box=createView();
  prop(box,"style",cover);
  prop(box,"pointerEvents","none");
  return box;
}
function anchoredText(v,cls,style) {
  const box=createView(),text=createText(v.label);
  prop(box,"style",{...anchor,left:v.x,top:v.y,width:0,height:0,flexDirection:"row",
    justifyContent:v.justify??"center",alignItems:v.align??"center",
    ...(v.opacity==null?{}:{opacity:v.opacity})});
  if (cls) prop(text,"class",cls);
  prop(text,"style",{flexShrink:0,...flattenStyle(style)});
  insert(box,text);
  return box;
}
function labels(mark,drawing,positions) {
  const q=mark.props;
  if (!("label" in q)) return drawing;
  const box=layer();
  insert(box,drawing);
  const names=computed(()=>texts(mark.rows(),q.label));
  each(box,()=>{
    const s=mark.p.layout(),strings=names();
    return s?.data.has(mark) && strings?positions(s,mark,strings):[];
  },v=>v,v=>{
    const cls=v.dark==null?q.labelClass:contrastClass(q.labelClass,v.dark);
    const pin=anchoredText(v,cls,q.labelStyle);
    if (!v.rim) return pin;
    const group=layer();
    if (q.labelLineClass || q.labelLineStyle) {
      const style=paintStyle(partClass(q.labelLineClass,mark.rows()[v.i],v.i),q.labelLineStyle);
      insert(group,plotCanvas({style:cover,draw(ctx) {
        ctx.beginPath();
        ctx.moveTo(...v.rim);
        ctx.lineTo(...v.elbow);
        ctx.lineTo(v.x,v.y);
        stroke(ctx,style);
      }}));
    }
    insert(group,pin);
    return group;
  });
  return box;
}
function barLabels(s,mark,names) {
  const out=[],data=s.positions.get(mark);
  const value=s.across?s.x:s[s.data.get(mark).axis];
  for (let i=0;i<names.length;i++) {
    const label=names[i];
    if (!label || !barRect(s,mark,i)) continue;
    const b=s.bands.center(i)-s.bands.width/2+s.groups.center(data.slot);
    const v=value.tick(data.v[i]),base=value.tick(data.base[i]);
    out.push(s.across?{i,label,x:v,y:b,justify:v>=base?"flex-start":"flex-end"}:
      {i,label,x:b,y:v,align:v<=base?"flex-end":"flex-start"});
  }
  return out;
}
function pieLabels(s,mark,names) {
  const out=[],r=ring(mark.props,s),gap=mark.props.labelGap??15;
  for (const {start,end,i} of s.data.get(mark).slices) {
    if (!names[i] || Math.abs(end-start)<Math.PI/360) continue;
    const a=(start+end)/2,dx=Math.sin(a),dy=-Math.cos(a);
    const d=r.outer+gap,at=t=>[r.x+t*dx,r.y+t*dy];
    out.push({i,label:names[i],x:r.x+(dx>0?d:-d),y:r.y+d*dy,
      justify:dx>0?"flex-start":"flex-end",rim:at(r.outer),elbow:at(d)});
  }
  return out;
}
export function PlotLabel(props) {
  const p=plots(),box=layer();
  hostAttributes(box,props);
  each(box,()=>{
    const s=p?.layout();
    if (!s) return [];
    const y=s[props.scale??"y"];
    return props.texts.map(t=>({x:s.x.tick(t.x),y:y.tick(t.y),label:t.text,align:"flex-start",
      justify:t.align==="right"?"flex-end":t.align==="center"?"center":"flex-start",
      cls:[props.class,t.class].filter(Boolean).join(" "),style:[props.style,t.style]}))
      .filter(v=>Number.isFinite(v.x) && Number.isFinite(v.y));
  },v=>v,v=>anchoredText(v,v.cls,v.style));
  return box;
}

// Only automatic, non-flat domains are aligned. Try at most twelve
// 1/2/5 intervals per axis, retaining zero when both include it.
function steps([lo,hi],max) {
  const unit=10**Math.floor(Math.log10((hi-lo)/max)),out=[];
  for (let k=0;k<4;k++) for (const factor of [1,2,5]) {
    const step=unit*10**k*factor;
    const a=Math.floor(lo/step+1e-9),b=Math.ceil(hi/step-1e-9);
    if (b>a && b-a<=max) out.push([a,b,step]);
  }
  return out;
}
function widen(lo,hi,n,step) {
  const extra=n-hi+lo,below=!lo?0:!hi?extra:Math.floor(extra/2);
  return [(lo-below)*step,(lo-below+n)*step];
}
function alignTicks(a,b,max) {
  if (!a || !b || a[0]>=a[1] || b[0]>=b[1]) return;
  const zero=a[0]<=0 && b[0]<=0 && a[1]>=0 && b[1]>=0;
  let best;
  const left=steps(a,max),right=steps(b,max);
  for (const [lo,hi,sa] of left) for (const [l,h,sb] of right) {
    const start=Math.min(lo,l),end=Math.max(hi,h);
    const n=zero?end-start:Math.max(hi-lo,h-l);
    if (n>max || n<1) continue;
    const dense=n>=Math.min(max,3);
    const fill=(a[1]-a[0])/(n*sa)+(b[1]-b[0])/(n*sb);
    if (best && (best.dense>dense || (best.dense===dense &&
        (best.fill>fill+1e-9 || (Math.abs(best.fill-fill)<=1e-9 && best.n>=n))))) continue;
    best={dense,fill,n,sa,sb,a:zero?[start*sa,end*sa]:widen(lo,hi,n,sa),b:zero?[start*sb,end*sb]:widen(l,h,n,sb)};
  }
  return best;
}
function ticks(map,count,values,len) {
  if (map.type!=="linear") {
    const n=map.n,limit=map.categories?.length??len;
    if (values) return {values:values.filter(v=>v>=0 && v<n),digits:0};
    const total=Math.min(n,count??n);
    const ids=[];
    for (let i=0;i<total;i++) {
      const at=total===1?0:Math.round(i*(n-1)/(total-1));
      if (at>=limit) break;
      ids.push(at);
    }
    return {values:ids,digits:0};
  }
  const {lo,hi}=map,d=hi-lo;
  count=count==null?null:clamp(Math.floor(count),0,10000);
  if (d===0) return {values:values?.filter(v=>v===lo)??(count===0?[]:[lo]),digits:0};
  const dx=d/(count||10),base=10**Math.floor(Math.log10(dx)),e=dx/base;
  const step=map.interval && count==null && !values ? map.interval:
    base*(e>=Math.sqrt(50)?10:e>=Math.sqrt(10)?5:e>=Math.SQRT2?2:1);
  const digits=clamp(-Math.floor(Math.log10(step)),0,15);
  if (values) return {digits,values:values.filter(v=>v>=lo-d*1e-9 && v<=hi+d*1e-9)};
  const out=[];
  if (count!==0 && step>0) {
    const start=Math.ceil(lo/step-1e-9),n=Math.floor(hi/step+1e-9)-start+1;
    for (let i=0;i<n && i<20000;i++) out.push(+((start+i)*step).toFixed(digits));
    if (!out.length && count===1) return ticks(map,2,null,len);
  }
  return {values:out,digits};
}
function tickLabel(v,digits) {
  const [a,b]=Math.abs(v).toFixed(digits).split(".");
  return (v<0?"−":"")+a.replace(/\B(?=(\d{3})+(?!\d))/g,",")+(b?"."+b:"");
}
export function Grid(props) {
  const mark=add("grid",props,()=>({}));
  return canvas(mark,(ctx,m,s)=>{
    let xs=props.x,ys=props.y;
    const y=s[props.scale??"y"];
    if (!xs && !ys) {
      const values=ticks(s.across?s.x:y,props.ticks,null,s.rows.length).values;
      if (s.across) xs=values;
      else ys=values;
    }
    const ratio=pixelRatio(),sharp=v=>(Math.floor(v*ratio)+0.5)/ratio;
    ctx.beginPath();
    for (const x of xs??[]) {
      const at=sharp(s.x.tick(x));
      ctx.moveTo(at,0);ctx.lineTo(at,s.height);
    }
    for (const v of ys??[]) {
      const at=sharp(y.tick(v));
      ctx.moveTo(0,at);ctx.lineTo(s.width,at);
    }
    stroke(ctx,paintOf(mark));
  });
}
function axisInsets(h,ticks,heights) {
  const pairs=[];
  for (const {value,fraction} of ticks) {
    const height=heights.get(value);
    if (height) pairs.push([fraction,height/2]);
  }
  let top=0,bottom=0;
  for (let k=0;k<4;k++) {
    top=0;
    for (const [f,r] of pairs) if (f<1) top=Math.max(top,(r-f*(h-bottom))/(1-f));
    top=Math.min(top,h/3);
    bottom=0;
    for (const [f,r] of pairs) if (f>0) bottom=Math.max(bottom,(r-(1-f)*(h-top))/f);
    bottom=Math.min(bottom,h/3);
  }
  return [top,bottom];
}
function axisPart(q,name,s,at) {
  const box=createView(),part=createView(),line=at==null;
  const style={...anchor,top:s.horizontal?s.edge:at??0,left:s.horizontal?at??0:s.edge,
    width:line&&s.horizontal?s.extent:0,height:line&&!s.horizontal?s.extent:0,
    flexDirection:s.horizontal?"column":"row",alignItems:line?"stretch":"center",
    justifyContent:s.forward?"flex-start":"flex-end"};
  prop(box,"style",style);
  prop(part,"class",q[name+"Class"]);
  prop(part,"style",{flexShrink:0,...flattenStyle(q[name+"Style"])});
  insert(box,part);
  return box;
}
export function PlotAxis(q) {
  const mark=add("axis",q,()=>({})),box=layer(),heights=new Map();
  hostAttributes(box,q);
  const inset=mark.inset=signal([0,0]);
  register(mark);
  const model=computed(()=>{
    const s=mark.p.layout();
    if (!s) return;
    const side=q.placement??"bottom",inside=q.labelPlacement==="inside";
    const horizontal=side==="bottom"||side==="top",extent=horizontal?s.width:s.height;
    const positive=side==="bottom"||side==="right",forward=positive!==inside;
    const edge=positive?(horizontal?s.height:s.width):0;
    const map=horizontal?s.x:s[q.scale??"y"];
    const {values,digits}=ticks(map,q.ticks,q.tickValues,s.rows.length);
    const labels=values.map((value,i)=>({
      value,at:map.tick(value),
      fraction:map.type!=="linear" || map.hi===map.lo?0.5:
        clamp(map.reverse?(value-map.lo)/(map.hi-map.lo):(map.hi-value)/(map.hi-map.lo)),
      label:q.format?String(q.format(value,i)):map.categories?.[value]??tickLabel(value,digits)
    }));
    return {horizontal,inside,extent,edge,forward,labels,needs:!horizontal && !inside && map.type==="linear"};
  });
  function update() {
    const s=model();
    const [a,b]=s?.needs?axisInsets(s.extent,s.labels,heights):[0,0];
    const [x,y]=inset.peek();
    if (Math.abs(a-x)>.001 || Math.abs(b-y)>.001) inset.set([a,b]);
  }
  effect(()=>{
    const labels=model()?.labels;
    if (labels && heights.size) {
      const active=new Set(labels.map(t=>t.value));
      for (const k of heights.keys()) if (!active.has(k)) heights.delete(k);
    }
    update();
  });
  each(box,()=>model() && (q.lineStyle || q.lineClass)?[model()]:[],m=>m,m=>axisPart(q,"line",m));
  each(box,()=>q.tickClass || q.tickStyle?model()?.labels??[]:[],t=>t,t=>axisPart(q,"tick",model(),t.at));
  each(box,()=>model()?.labels??[],t=>t,t=>{
    const s=model(),a=createView(),window=createView(),label=createView(),text=createText(t.label);
    const {horizontal,inside,extent,edge,forward}=s;
    const room=Math.max(0,Math.min(t.at,extent-t.at));
    const pos=horizontal?
      {left:t.at-room,width:room*2,...(forward?{top:edge}:{bottom:mark.p.size().height-edge})}:
      {left:edge,width:0,top:inside?0:t.at-extent,height:inside?t.at:extent*2};
    prop(a,"style",{position:"absolute",flexDirection:"row",...pos,justifyContent:forward?"flex-start":"flex-end"});
    prop(window,"style",horizontal?{flexGrow:1,flexBasis:0,minWidth:0,flexDirection:"row",
      justifyContent:t.at<=extent/2?"flex-start":"flex-end"}:{flexShrink:0});
    prop(label,"style",{flexShrink:0,...(horizontal?{marginLeft:"auto",marginRight:"auto"}:
      {marginTop:"auto",marginBottom:inside?0:"auto"})});
    if (s.needs) atSize(label,({height})=>{
      if (Math.abs((heights.get(t.value)??0)-height)<1) return;
      heights.set(t.value,height);
      update();
    });
    prop(text,"class",q.labelClass);
    prop(text,"style",q.labelStyle);
    insert(label,text);insert(window,label);insert(a,window);
    return a;
  });
  return box;
}

// Bind opacity once per row. Mouse movement updates only the two shared
// animation values, never the recorded paths.
function rowOpacity(mark,span) {
  const p=mark.p,q=mark.props;
  if (!("inactiveOpacity" in q) || p.props.interactive===false) return;
  const index=createAnimatedValue(-1),end=span && createAnimatedValue(-1),fade=createAnimatedValue(0);
  let visible=false;
  effect(()=>{
    const i=span?span(p.hover()):p.hover();
    if (i!=null) {
      index.set(span?i.first:i);
      if (span) end.set(i.last);
    }
    if ((i!=null)===visible) return;
    visible=i!=null;
    const motion=visible?p.props.motion?.enter:p.props.motion?.exit;
    if (motion?.duration && !reduceMotion()) fade.timing(+visible,motion);
    else fade.set(+visible);
  });
  return (i,last=i)=>{
    const other=clamp(q.inactiveOpacity??1);
    if (other===1) return 1;
    if (span) {
      const a=end.interpolate({inputRange:[i-1,i],outputRange:[0,1],extrapolate:"clamp"});
      const b=index.interpolate({inputRange:[last,last+1],outputRange:[1,0],extrapolate:"clamp"});
      return a.mul(b).add(-1).mul(1-other).mul(fade).add(1);
    }
    const weight=index.interpolate({inputRange:[i-1,i,i+1],outputRange:[other-1,0,other-1],extrapolate:"clamp"});
    return weight.mul(fade).add(1);
  };
}
export function Rule(props) {
  const mark=add("rule",props,barData),opacity=rowOpacity(mark);
  return canvas(mark,(ctx,m,s)=>{
    const style=paintOf(mark),axis=s.across?s.x:s[m.axis];
    for (let i=0;i<m.values.length;i++) {
      if (!Number.isFinite(m.values[i]) || !Number.isFinite(m.base[i])) continue;
      const a=axis.tick(m.base[i]),b=axis.tick(m.values[i]);
      const c=s.across?s.y.tick(i):s.x.tick(s.xValues?.[i]??i,i);
      if (!Number.isFinite(c)) continue;
      if (opacity) ctx.globalAlpha=opacity(i);
      ctx.beginPath();
      const q=growth(mark,i,m.values.length),end=q?q.mul(b-a).add(a):b;
      if (s.across) {ctx.moveTo(a,c);ctx.lineTo(end,c);}
      else {ctx.moveTo(c,a);ctx.lineTo(c,end);}
      stroke(ctx,style,m.colors?.[i]);
    }
  });
}
function radii(rows,q) {
  const sizes=column(rows,q.r??3),scale=q.rScale;
  if (typeof q.r==="number" || !scale) return sizes;
  const root=v=>Math.sign(v)*Math.sqrt(Math.abs(v));
  const [lo,hi]=(scale.domain??[0,extent(null,sizes)?.[1]??0]).map(root);
  const [a,b]=scale.range;
  return sizes.map(v=>!Number.isFinite(v)?NaN:Math.max(0,a+(b-a)*(lo===hi ? 0.5 : clamp((root(v)-lo)/(hi-lo)))));
}
export function Dot(props) {
  const mark=add("dot",props,(p,q,rows)=>({
    axis:q.scale??"y",values:column(rows,q.value??p.props.y),colors:colors(p,q,rows),r:radii(rows,q)
  }));
  const opacity=rowOpacity(mark);
  const geometry=computed(()=>{
    const s=mark.p.layout(),m=s?.data.get(mark);
    const drawn=[],at=[];
    if (m?.values) for (let i=0;i<m.values.length;i++) {
      const v=m.values[i],r=m.r[i];
      if (!Number.isFinite(v) || !(r>0)) continue;
      const raw=s.xValues?.[i],x=s.x.tick(s.across?v:Number.isFinite(raw)?raw:i,i);
      const y=s.across?s.y.tick(i):s[m.axis].tick(v);
      if (!Number.isFinite(x) || !Number.isFinite(y)) continue;
      drawn.push(at[i]={i,x,y,r});
    }
    drawn.sort((a,b)=>b.r-a.r);
    return {drawn,at};
  });
  mark.hit=(s,x,y)=>{
    const {drawn}=geometry(),reach=props.hitRadius??8;
    let found=null,best=Infinity;
    for (let i=drawn.length-1;i>=0;i--) {
      const d=drawn[i],dx=d.x-x,dy=d.y-y,r=d.r+reach;
      const distance=dx*dx+dy*dy;
      if (r>=0 && distance<=r*r && distance<best) {
        best=distance;
        found=d.i;
      }
    }
    return found;
  };
  mark.center=(_,i)=>{
    const d=geometry().at[i];
    return d && [d.x,d.y];
  };
  return canvas(mark,(ctx,m)=>{
    const style=paintOf(mark);
    for (const d of geometry().drawn) {
      ctx.beginPath();
      if (opacity) ctx.globalAlpha=opacity(d.i);
      const q=growth(mark,d.i,m.values.length);
      ctx.arc(d.x,d.y,q?q.mul(d.r):d.r,0,tau);
      fill(ctx,style,m.colors?.[d.i]);
      stroke(ctx,style,m.colors?.[d.i],"none");
    }
  });
}

function categories(scale,data,field) {
  if (scale.type!=="band" || scale.domain) return scale;
  let domain;
  for (const m of data.values()) if (m[field]) {
    domain??=new Set();
    for (const name of m[field]) if (name) domain.add(name);
  }
  return domain?{...scale,domain:[...domain]}:scale;
}
function packed(color) {
  const v=plotColor(color);
  if (!v) return NaN;
  let n=0;
  for (const c of v) n=n*256+Math.round(c*255);
  return n;
}
function shadePositions(scale,values,extent) {
  const pivot=scale.pivot??0,diverge=scale.type==="diverging";
  const [a,b]=extent??[0,0];
  const span=Math.max(Math.abs(a-pivot),Math.abs(b-pivot));
  const [lo,hi]=scale.domain??(diverge?[pivot-span,pivot+span]:[a,b]);
  const positions=values.map(v=>{
    if (!Number.isFinite(v)) return NaN;
    if (!diverge) return lo===hi?0.5:(v-lo)/(hi-lo);
    const d=v<pivot?pivot-lo:hi-pivot;
    return d===0?0.5:0.5+(v-pivot)/d/2;
  });
  if (positions.length && scale.range.length) {
    plotShades(positions.buffer,Uint32Array.from(scale.range,packed).buffer);
  } else positions.fill(NaN);
  if (scale.unknown!=null) {
    const unknown=Float64Array.of(packed(scale.unknown));
    plotShades(unknown.buffer,null);
    for (let i=0;i<positions.length;i++) if (!Number.isFinite(positions[i])) positions[i]=unknown[0];
  }
  return positions;
}
function contrastClass(cls,dark) {
  if (!cls) return cls;
  const base=[],active=[];
  for (const part of cls.split(/\s+/)) {
    if (part.startsWith("data-dark:")) {
      if (dark) active.push(part.slice(10));
    } else base.push(part);
  }
  return base.concat(active).join(" ");
}
function gridStep({cells,byRow},index,dir,edge,vertical) {
  const here=byRow[index];
  let best;
  if (!here) {
    for (const v of cells) {
      if (!best || dir*(v.y-best.y || v.x-best.x)<0) best=v;
    }
    return best?.i??null;
  }
  const axis=vertical?"y":"x",fixed=vertical?"x":"y";
  let score=Infinity;
  for (const v of cells) {
    if (v[fixed]!==here[fixed]) continue;
    const delta=dir*(v[axis]-here[axis]);
    if ((edge || delta>0) && delta<score) {best=v;score=delta;}
  }
  return best?.i??index;
}
function cellGeometry(s,m,shades) {
  const cells=[],byRow=[];
  if (!s?.x.categories || !s.y.categories || !m?.columns || !m.lines) return {cells,byRow};
  const xs=new Map(s.x.categories.map((k,i)=>[k,s.x.center(i)]));
  const ys=new Map(s.y.categories.map((k,i)=>[k,s.y.center(i)]));
  const width=s.x.width,height=s.y.width;
  const reach=Math.max(s.x.step-width,s.y.step-height,0)+1;
  if (width>0 && height>0) for (let i=0;i<m.columns.length;i++) {
    const x=xs.get(m.columns[i]),y=ys.get(m.lines[i]),rgba=shades?.[i];
    if (x==null || y==null || (m.ramp && !Number.isFinite(rgba))) continue;
    const color=Number.isFinite(rgba)?"#"+(rgba>>>0).toString(16).padStart(8,"0"):undefined;
    cells.push(byRow[i]={i,x,y,color,dark:rgba>=4294967296});
  }
  return {cells,byRow,width,height,reach};
}
export function Cell(props) {
  const mark=add("cell",props,(p,q,rows)=>{
    const scale=p.props.colorScale,ramp=scale!=null && scale.type!=="ordinal";
    return {columns:texts(rows,q.x),lines:texts(rows,q.y),scale,ramp,
      levels:ramp?column(rows,q.value):null,colors:ramp?null:colors(p,q,rows)};
  });
  const opacity=rowOpacity(mark);
  const shades=computed(()=>{
    const m=mark.data();
    if (m.ramp) {
      if (!m.levels) return;
      let domain;
      if (!m.scale.domain) for (const other of mark.p.marks()) {
        if (other.kind==="cell") domain=extent(domain,other.data().levels);
      }
      return shadePositions(m.scale,m.levels,domain);
    }
    if (!m.colors?.length) return;
    const colors=Float64Array.from(m.colors,packed);
    plotShades(colors.buffer,null);
    return colors;
  });
  const geometry=computed(()=>cellGeometry(mark.p.layout(),mark.data(),shades()));
  mark.hit=(s,x,y)=>{
    const {cells,width,height,reach}=geometry();
    let best=Infinity,result=null;
    for (const v of cells) {
      const dx=Math.max(0,Math.abs(v.x-x)-width/2),dy=Math.max(0,Math.abs(v.y-y)-height/2);
      const d=dx*dx+dy*dy;
      if (d===0) return v.i;
      if (d<best && d<=reach*reach) {best=d;result=v.i;}
    }
    return result;
  };
  mark.grid=(...args)=>gridStep(geometry(),...args);
  mark.center=(_,i)=>{
    const cell=geometry().byRow[i];
    return cell && [cell.x,cell.y];
  };
  const drawing=canvas(mark,(ctx,m,s)=>{
    const style=paintOf(mark),{cells,width,height}=geometry();
    for (const v of cells) {
      if (opacity) ctx.globalAlpha=opacity(v.i);
      ctx.beginPath();
      const q=growth(mark,v.i,s.rows.length);
      if (q) rounded(ctx,q.mul(-width/2).add(v.x),q.mul(-height/2).add(v.y),q.mul(width),q.mul(height),props.cornerRadii);
      else rounded(ctx,v.x-width/2,v.y-height/2,width,height,props.cornerRadii);
      fill(ctx,style,v.color);
      stroke(ctx,style,v.color,"none");
    }
  });
  const group=labels(mark,drawing,(_,mark,names)=>geometry().cells.filter(v=>names[v.i]).map(v=>({
    ...v,label:names[v.i],opacity:opacity?.(v.i)
  })));
  if (!("hoverCellClass" in props || "hoverCellStyle" in props)) return group;
  const box=layer();
  insert(box,group);
  cond(box,()=>geometry().byRow[mark.p.hover()],()=>{
    const el=createView();
    bindProp(el,"class",()=>props.hoverCellClass);
    bindProp(el,"style",()=>{
      const {byRow,width,height}=geometry(),v=byRow[mark.p.hover()];
      if (!v) return {display:"none"};
      return {...anchor,width,height,left:v.x-width/2,top:v.y-height/2,...flattenStyle(props.hoverCellStyle)};
    });
    return el;
  });
  return box;
}

function pointDots(props,drawing,positions) {
  const holder=layer();
  insert(holder,drawing);
  each(holder,()=>props.dot?positions():[],p=>p,([x,y])=>{
    const a=createView(),dot=createView();
    prop(a,"style",{...anchor,left:x,top:y,width:0,height:0,alignItems:"center",justifyContent:"center"});
    prop(dot,"class",props.dotClass);
    prop(dot,"style",{flexShrink:0,...flattenStyle(props.dotStyle)});
    insert(a,dot);
    return a;
  });
  return holder;
}
function spoke(i,n,start,end) {
  const steps=Math.abs(end-start)>=tau-1e-6?n:n-1;
  return steps>0?start+(end-start)*i/steps:start;
}
function polar(r,a,d) {return [r.x+Math.sin(a)*d,r.y-Math.cos(a)*d];}
function radialValue(r,map,v) {
  const f=map.hi===map.lo?0.5:(v-map.lo)/(map.hi-map.lo);
  return r.inner+(r.outer-r.inner)*f;
}
function tracePolar(ctx,points,curve,closed,join=false) {
  const n=points.length;
  if (!n) return;
  if (join) ctx.lineTo(...points[0]); else ctx.moveTo(...points[0]);
  const loop=closed && n>2;
  for (let i=0;i<(loop?n:n-1);i++) {
    const a=points[i],b=points[(i+1)%n];
    if (curve==="natural") {
      const prev=points[loop?(i+n-1)%n:Math.max(0,i-1)];
      const next=points[loop?(i+2)%n:Math.min(i+2,n-1)];
      ctx.bezierCurveTo(a[0]+(b[0]-prev[0])/6,a[1]+(b[1]-prev[1])/6,
        b[0]-(next[0]-a[0])/6,b[1]-(next[1]-a[1])/6,...b);
    } else {
      if (curve==="stepAfter") ctx.lineTo(b[0],a[1]);
      ctx.lineTo(...b);
    }
  }
  if (loop) ctx.closePath();
}
export function RadialGrid(props) {
  const mark=add("radialGrid",props,()=>({}));
  return canvas(mark,(ctx,m,s)=>{
    const r=ring(props,s),start=props.startAngle??0,end=props.endAngle??tau;
    const angles=Array.from({length:s.rows.length},(_,i)=>spoke(i,s.rows.length,start,end));
    ctx.beginPath();
    if (s.y.type==="linear") for (const value of props.rings??[]) {
      const d=radialValue(r,s.y,value);
      if (!(d>0)) continue;
      if (props.circular) {
        ctx.moveTo(...polar(r,start,d));
        ctx.arc(r.x,r.y,d,start-Math.PI/2,end-Math.PI/2,end<start);
      } else tracePolar(ctx,angles.map(a=>polar(r,a,d)),"linear",true);
    }
    if (props.spokes) for (const a of angles) {
      ctx.moveTo(...polar(r,a,r.inner));
      ctx.lineTo(...polar(r,a,r.outer));
    }
    stroke(ctx,paintOf(mark));
  });
}
export function RadialLine(props) {
  const mark=add("radial",props,(p,q,rows)=>({
    axis:"y",values:column(rows,q.radius??p.props.y),angles:column(rows,q.angle)
  }));
  const geometry=computed(()=>{
    const s=mark.p.layout(),m=s?.data.get(mark);
    if (s?.y.type!=="linear" || !m?.values) return;
    const r=ring(props,s),n=m.values.length,start=props.startAngle??0,end=props.endAngle??tau;
    const vertices=[],positions=[],byRow=[];
    for (let i=0;i<n;i++) {
      const angle=m.angles?.[i]??spoke(i,n,start,end);
      if (!Number.isFinite(angle) || !Number.isFinite(m.values[i])) continue;
      vertices.push({angle,i});
      positions.push(byRow[i]=polar(r,angle,radialValue(r,s.y,m.values[i])));
    }
    return {r,vertices,positions,byRow};
  });
  mark.center=(_,i)=>geometry()?.byRow[i];
  mark.hit=(_,x,y)=>{
    const g=geometry();
    if (!g) return null;
    const {r,vertices}=g,dx=x-r.x,dy=y-r.y;
    if (dx*dx+dy*dy>r.outer*r.outer) return null;
    const angle=Math.atan2(dy,dx)+Math.PI/2;
    let best=Infinity,result=null;
    for (const v of vertices) {
      const diff=Math.abs((angle-v.angle)%tau);
      const d=Math.min(diff,tau-diff);
      if (d<best) {best=d;result=v.i;}
    }
    return result;
  };
  const drawing=canvas(mark,(ctx,_,s)=>{
    const g=geometry();
    if (!g?.positions.length) return;
    const {positions,r,vertices}=g;
    const style=paintOf(mark),curve=props.curve??"linear",closed=!!props.closed;
    if (style.fill!=null || props.backgroundClass || props.backgroundStyle) {
      const bg=paintStyle(props.backgroundClass,props.backgroundStyle);
      ctx.beginPath();
      tracePolar(ctx,positions,curve,closed);
      if (r.inner>0) {
        const inner=vertices.map(v=>polar(r,v.angle,r.inner)).reverse();
        tracePolar(ctx,inner,curve,closed,!closed);
      } else if (!closed) ctx.lineTo(r.x,r.y);
      ctx.closePath();
      fill(ctx,style,null,bg,[0,0,s.width,s.height]);
    }
    ctx.beginPath();
    tracePolar(ctx,positions,curve,closed);
    stroke(ctx,style);
  });
  return "dot" in props?pointDots(props,drawing,()=>geometry()?.positions??[]):drawing;
}

const appearanceScope=context(null);
export function PlotAppearScope(props) {
  const root=createView();
  hostAttributes(root,props);
  forward(root,props,"style");
  forwardClasses(root,props);
  const id=computed(()=>props.id);
  const memory=computed(()=>({id:id(),finished:new Set(),replaces:new Map()}));
  child(root,()=>appearanceScope.Provider({value:memory,get children(){return props.children;}}),true);
  return root;
}
function appear(p) {
  if (!("appearGeneration" in p.props)) return;
  const scope=appearanceScope(),time=createAnimatedValue(1),current=signal(null);
  const sized=computed(()=>!!p.size());
  let last,held,live=true,epoch=0;
  cleanup(()=>{live=false;});
  effect(()=>{
    const generation=p.props.appearGeneration;
    if (!sized()) return;
    const memory=scope?.(),id=++epoch;
    if (last!==memory) {last=memory;held=undefined;}
    const seen=memory?.finished.has(generation);
    function finish() {
      if (!memory || generation==null) return;
      const replaced=memory.replaces.get(generation);
      memory.replaces.delete(generation);
      if (replaced!==generation) memory.finished.delete(replaced);
      if (held!==generation) memory.finished.delete(held);
      held=generation;
      memory.finished.add(generation);
    }
    const timing=untracked(()=>p.props.motion?.appear);
    if (generation==null || seen || !timing?.duration || reduceMotion()) {
      time.set(1);
      current.set(null);
      if (seen) held=generation;
      else finish();
      return;
    }
    if (held!=null && memory) memory.replaces.set(generation,held);
    const state={time,easing:timing.easing??"easeInOut",finished:false};
    time.set(0);
    current.set(state);
    time.timing(1,{...timing,easing:"linear"}).then(result=>{
      if (!live || epoch!==id || !result.finished) return;
      // Keep the final recording until the next data or geometry change.
      // Completion itself needs no second traversal of the series.
      state.finished=true;
      finish();
    });
  });
  return current;
}
function growth(mark,index,n) {
  const a=mark.p.appear?.();
  if (!a || a.finished) return;
  const spread=n>1?clamp(mark.props.stagger??0,0,.95):0;
  const start=n>1?spread*index/(n-1):0;
  return a.time.interpolate({inputRange:[start,start+1-spread],outputRange:[0,1],extrapolate:"clamp",easing:a.easing});
}

// A forest is built once per dataset. Walking from the roots drops
// cycles and their descendants, without recursion on user-supplied depth.
function forest(p,q,rows) {
  const ids=texts(rows,q.id),parents=texts(rows,q.parent),values=column(rows,q.value);
  const byId=new Map(),roots=[];
  const nodes=rows.map((d,i)=>{
    const id=ids?(ids[i]??""):String(i);
    const node={id,i,children:[],sum:0};
    if (!byId.has(id)) byId.set(id,node);
    return node;
  });
  for (const n of nodes) {
    const key=parents?.[n.i],parent=key?byId.get(key):null;
    (parent?parent.children:roots).push(n);
  }
  const reachable=roots.slice();
  for (const n of reachable) for (const c of n.children) reachable.push(c);
  const order=list=>{
    const shown=list.filter(n=>n.sum>0);
    if (q.sort!=="data") shown.sort((a,b)=>b.sum-a.sum);
    return shown;
  };
  for (let i=reachable.length-1;i>=0;i--) {
    const n=reachable[i],v=values?.[n.i];
    if (!n.children.length) n.sum=v>0?v:0;
    else {
      n.children=order(n.children);
      for (const c of n.children) n.sum=Math.min(Number.MAX_VALUE,n.sum+c.sum);
    }
  }
  const scale=p.props.colorScale,ramp=scale && scale.type!=="ordinal";
  const levels=ramp && column(rows,q.colorValue);
  let shades;
  if (levels) shades=shadePositions(scale,levels,extent(null,levels));
  else {
    const inks=colors(p,q,rows);
    if (inks?.length) {
      shades=Float64Array.from(inks,packed);
      plotShades(shades.buffer,null);
    }
  }
  return {roots:order(roots),shades,rows,labels:texts(rows,q.label),groupLabels:texts(rows,q.groupLabel)};
}
function level(p,depth) {
  return Math.max(0,(Array.isArray(p)?p[Math.min(depth,p.length-1)]:p)??0);
}
function tileSiblings(q,rows,depth,area,parent) {
  const gap=level(q.paddingInner,depth)/2;
  const buf=new Float64Array(5*(1+rows.length));
  buf.set([q.ratio??1.61803398875,area[0]-gap,area[1]-gap,area[2]+gap,area[3]+gap]);
  for (let i=0;i<rows.length;i++) buf[5*(i+1)]=rows[i].sum;
  plotTiles(buf.buffer);
  const placed=[];
  let header=level(q.paddingTop,depth);
  for (let j=0;j<rows.length;j++) {
    const k=5*j+6,n=rows[j];
    const x=buf[k]+gap,y=buf[k+1]+gap,r=buf[k+2]-gap,b=buf[k+3]-gap;
    if (n.children.length && (r-x<2*header || b-y<2*header)) header=0;
    const left=Math.round(x),top=Math.round(y),w=Math.round(r)-left,h=Math.round(b)-top;
    if (w<1 || h<1) continue;
    placed.push({n,i:n.i,rect:[left,top,w,h],depth,root:parent?.root??placed.length});
  }
  for (const v of placed) v.header=header;
  return placed;
}
function treeLayout(q,m,size) {
  if (!size) return;
  const {width,height}=size;
  const roots=tileSiblings(q,m.roots,0,[0,0,width,height]);
  const stack=roots.slice().reverse(),spots=[],poses=new Map(),byRow=[];
  const groups=new Map(),leaves=new Map();
  while (stack.length) {
    const v=stack.pop();
    if (v.end) {v.end.last=spots.length-1;continue;}
    const {rect,i,depth,n}=v;
    const [x,y,w,h]=rect;
    if (n.children.length) {
      const pad=level(q.paddingOuter,depth);
      v.content=[x+pad,y+pad+v.header,x+w-pad,y+h-pad];
      if (v.content[2]>v.content[0] && v.content[3]>v.content[1]) {
        v.children=tileSiblings(q,n.children,depth+1,v.content,v);
      }
    }
    v.group=!!v.children?.length;
    v.first=v.last=spots.length;
    if (v.group) {
      stack.push({end:v});
      for (let k=v.children.length-1;k>=0;k--) stack.push(v.children[k]);
    }
    v.key=n.id;
    poses.set(v.key,rect);
    byRow[i]=v;
    spots.push(v);
    const rgba=m.shades?.[i];
    if (Number.isFinite(rgba)) v.color="#"+(rgba>>>0).toString(16).padStart(8,"0");
    v.dark=rgba>=4294967296;
    v.label=v.group?(v.header?m.groupLabels?.[i]:null):m.labels?.[i];
    if (!v.group && v.label && q.valueLabel) v.value=q.valueLabel(m.rows[i],n.sum);
    const classes=partClass(v.group?q.groupClass:q.leafClass,m.rows[i],i)??"";
    const layers=v.group?groups:leaves;
    if (!layers.has(classes)) layers.set(classes,{classes,group:v.group,items:[]});
    layers.get(classes).items.push(v);
  }
  return {width,height,poses,spots,byRow,roots,layers:[...groups.values(),...leaves.values()]};
}
function boxDistance([x,y,w,h],px,py) {
  const dx=Math.max(0,x-px,px-x-w),dy=Math.max(0,y-py,py-y-h);
  return dx*dx+dy*dy;
}
function treeHit(roots,x,y,reach) {
  let best=null;
  for (let rows=roots;rows.length;) {
    let d=Infinity,near;
    for (const v of rows) {
      const dist=boxDistance(v.rect,x,y);
      if (dist<d) {near=v;d=dist;}
      if (!dist) break;
    }
    if (!near || d>reach*reach) break;
    best=near.i;
    if (!near.group) break;
    const [l,t,r,b]=near.content;
    if (x<l || x>r || y<t || y>b) break;
    reach=Infinity;
    rows=near.children;
  }
  return best;
}

function interpolatePose(a,b,t) {
  return a && t?b.map((v,i)=>v===a[i]?v:t.mul(v-a[i]).add(a[i])):b;
}
function boxStyle([left,top,width,height]) {
  return {...anchor,left,top,width,height};
}
function hoverBox(root,props,p,spot) {
  if (!("hoverClass" in props || "hoverStyle" in props)) return;
  const over=computed(()=>spot(p.hover()));
  cond(root,over,()=>{
    const el=createView();
    bindProp(el,"class",()=>props.hoverClass);
    bindProp(el,"style",()=>over()?{...boxStyle(over().rect),...flattenStyle(props.hoverStyle)}:{display:"none"});
    return el;
  });
}
function treeLabel(q,v,alpha,moving,progress) {
  const box=createView(),inner=createView(),name=createText(v.label);
  const [left,top,width,h]=v.rect,height=v.group?v.header:h;
  const center=!v.group && q.labelPlacement==="center";
  bindProp(box,"style",()=>{
    const state=moving(),a=state?.previous.get(v.key);
    const style={...anchor,left,top,width,height,overflow:"hidden"};
    if (a) {
      const dx=a[0]-left,dy=a[1]-top;
      style.transform=[{translateX:progress.mul(-dx).add(dx)},{translateY:progress.mul(-dy).add(dy)}];
    }
    if (state && !a) style.opacity=alpha==null?progress:progress.mul(alpha);
    else if (alpha!=null) style.opacity=alpha;
    return style;
  });
  const cls=contrastClass(v.group?q.groupLabelClass:q.labelClass,v.dark);
  const style=flattenStyle(v.group?q.groupLabelStyle:q.labelStyle);
  const padding={},font={};
  for (const k in style) (k.startsWith("padding")?padding:font)[k]=style[k];
  if (cls) {
    const pad=[],text=[];
    for (const token of cls.split(/\s+/)) (/^p[xytrblse]?-/.test(token)?pad:text).push(token);
    prop(inner,"class",pad.join(" "));
    prop(name,"class",text.join(" "));
  }
  prop(inner,"style",{flex:1,overflow:"hidden",...(center?{justifyContent:"center",alignItems:"center"}:{alignItems:"flex-start"}),...padding});
  const room=signal(),line=signal();
  atSize(inner,v=>room.set(v));
  atSize(name,v=>line.set(v));
  const fits=computed(()=>room() && line() && line().height<=room().height+.5 && 2*line().height<=room().width);
  prop(name,"numberOfLines",1);
  bindProp(name,"style",()=>({flexShrink:0,maxWidth:"100%",...font,...(fits()?{}:{opacity:0})}));
  insert(inner,name);
  if (v.value) {
    const value=createText(String(v.value)),measured=signal();
    atSize(value,v=>measured.set(v));
    if (q.valueLabelClass) prop(value,"class",contrastClass(q.valueLabelClass,v.dark));
    bindProp(value,"style",()=>{
      const size=measured(),show=fits() && size && line().height+size.height<=room().height+.5 && size.width<=room().width+.5;
      return {flexShrink:0,...flattenStyle(q.valueLabelStyle),...(show?{}:{opacity:0,position:"absolute"})};
    });
    insert(inner,value);
  }
  insert(box,inner);
  return box;
}
export function Treemap(q) {
  const mark=add("treemap",q,forest),p=mark.p,root=layer();
  hostAttributes(root,q,["hoverStyle"]);
  const layout=computed(()=>treeLayout(q,mark.data(),p.size()));
  const {moving,progress}=movePoses(p,layout);
  const alpha=rowOpacity(mark,i=>layout()?.byRow[i]);
  mark.hit=(_,x,y)=>treeHit(layout().roots,x,y,level(q.paddingInner,0)+1);
  mark.center=(_,i)=>{
    const box=layout()?.byRow[i]?.rect;
    return box && [box[0]+box[2]/2,box[1]+box[3]/2];
  };
  register(mark);
  each(root,()=>layout()?.layers??[],v=>v,layer=>{
    const style=paintStyle(layer.classes,layer.group?q.groupStyle:q.leafStyle);
    return plotCanvas({style:{...cover,opacity:style.opacity??1},draw(ctx) {
      const anim=moving(),scene=layout();
      for (const v of layer.items) {
        const [x,y,w,h]=v.rect;
        let rect=v.rect;
        const t=growth(mark,v.root,scene.roots.length);
        if (t) rect=[t.mul(-w/2).add(x+w/2),t.mul(-h/2).add(y+h/2),t.mul(w),t.mul(h)];
        else if (anim) rect=interpolatePose(anim.previous.get(v.key)??[x+w/2,y+h/2,0,0],v.rect,progress);
        if (alpha) ctx.globalAlpha=alpha(v.first,v.last);
        ctx.beginPath();
        rounded(ctx,...rect,q.cornerRadii);
        fill(ctx,style,v.color);
        stroke(ctx,style,v.color,"none");
      }
    }});
  });
  each(root,()=>layout()?.spots.filter(v=>v.label)??[],v=>v,v=>treeLabel(q,v,alpha?.(v.first,v.last),moving,progress));
  hoverBox(root,q,p,i=>layout()?.byRow[i]);
  return root;
}

function flowLayout(q,rows,links,size) {
  if (!size) return;
  const {width,height}=size,poses=new Map(),nodes=[],edges=new Map();
  const minimum=Math.max(0,q.minLinkWidth??1),bleed=8+Math.ceil(minimum/2);
  const params=Float64Array.of(width,height,Math.max(0,q.nodeWidth??24),Math.max(0,q.nodePadding??8),
    Math.max(0,["justify","left","right","center"].indexOf(q.nodeAlign)),Math.max(0,q.iterations??6),minimum,+(q.valueScale==="sqrt"));
  const scene={width,height,poses,nodes,edges,bleed};
  if (rows.length===0) return scene;
  const boxes=new Float64Array(rows.length*6),ribbons=new Float64Array(links.length*6);
  for (let i=0;i<links.length;i++) {
    const link=links[i];
    ribbons[i*6]=number(link?.source);
    ribbons[i*6+1]=number(link?.target);
    ribbons[i*6+2]=number(link?.value);
  }
  if (!plotFlows(params.buffer,boxes.buffer,ribbons.buffer)) return scene;
  for (let i=0;i<rows.length;i++) {
    const j=i*6,rect=[boxes[j],boxes[j+1],boxes[j+2],boxes[j+3]];
    nodes.push({i,rect,total:boxes[j+4],side:boxes[j+5]});
    poses.set(i,rect);
  }
  const counts=new Map();
  for (let i=0;i<links.length;i++) {
    const link=links[i],pair=link.source+"/"+link.target;
    const n=counts.get(pair)??0;
    counts.set(pair,n+1);
    if (!(number(link.value)>0)) continue;
    const key=pair+"/"+n,j=i*6;
    const path=[ribbons[j],ribbons[j+1],ribbons[j+2],ribbons[j+3],ribbons[j+4],ribbons[j+5]];
    path.push((path[0]+path[3])/2);
    edges.set(key,{i,link,path});
    poses.set(key,path);
  }
  return scene;
}
function ribbonOpacity(p,link,dim,base) {
  const away=createAnimatedValue(0);
  let target=0;
  effect(()=>{
    const i=p.hover(),l=link();
    if (!l) return;
    const next=i==null || i===l.source || i===l.target?0:1;
    if (target===next) return;
    target=next;
    const motion=i==null?p.props.motion?.exit:p.props.motion?.pointer;
    if (motion && !reduceMotion()) {
      if (i==null) away.timing(next,motion);
      else away.spring(next,motion);
    } else away.set(next);
  });
  const alpha=away.mul(-dim).add(1);
  if (base!=null) alpha.__baseOpacity=base;
  return alpha;
}
function flowCanvas(mark,layout,motion,key,back) {
  const {p,props:q}=mark,isNode=typeof key==="number";
  const item=()=>isNode?layout()?.nodes[key]:layout()?.edges.get(key);
  const part=isNode?"node":back?"linkBackground":"link";
  const paint=computed(()=>{
    const v=item();
    return v?paintStyle(partClass(q[part+"Class"],isNode?mark.rows()[key]:v.link,v.i),q[part+"Style"]):{};
  });
  const dim=!isNode && clamp(q.hoverDim??0);
  const alpha=dim?ribbonOpacity(p,()=>item()?.link,dim,paint().opacity):null;
  return plotCanvas({
    get style(){
      const s=layout(),b=isNode?8:s.bleed;
      return {...anchor,left:-b,top:-b,width:s.width+2*b,height:s.height+2*b,opacity:alpha??paint().opacity??1};
    },
    draw(ctx) {
      const v=item();
      if (!v) return;
      const s=layout(),b=isNode?8:s.bleed,style=paint();
      ctx.translate(b,b);
      const t=growth(mark,0,1);
      if (t) {
        ctx.beginPath();
        ctx.rect(-b,-b,t.mul(s.width+2*b),s.height+2*b);
        ctx.clip();
      }
      const anim=motion.moving(),a=anim?.previous.get(key);
      ctx.beginPath();
      if (isNode) {
        const [x,y,w,h]=v.rect;
        const rect=anim?interpolatePose(a??[x,y+h/2,w,0],v.rect,motion.progress):v.rect;
        rounded(ctx,...rect,q.nodeCornerRadius);
        fill(ctx,style);
        stroke(ctx,style,null,"none");
        return;
      }
      const path=v.path;
      const [sx,st,sb,tx,tt,tb,mx]=interpolatePose(a,path,motion.progress);
      ctx.moveTo(sx,st);
      ctx.bezierCurveTo(mx,st,mx,tt,tx,tt);
      ctx.lineTo(tx,tb);
      ctx.bezierCurveTo(mx,tb,mx,sb,sx,sb);
      ctx.closePath();
      if (back) {
        const top=Math.min(path[1],path[4]);
        const ink=background(ctx,style,path[0],top,path[3]-path[0],Math.max(path[2],path[5])-top);
        if (ink!=null) {ctx.fillStyle=ink;ctx.fill();}
      } else {
        if (style.fill!=null || !(q.linkBackgroundClass || q.linkBackgroundStyle)) fill(ctx,style);
        stroke(ctx,style,null,"none");
      }
    }
  });
}
function flowLabel(mark,layout,motion,i) {
  const q=mark.props,box=createView(),part=createView(),height=signal(0);
  const node=()=>layout()?.nodes[i],at=()=>mark.rows()[i];
  atSize(part,size=>height.set(size.height));
  bindProp(box,"style",()=>{
    const v=node();
    if (!v) return {display:"none"};
    const before=v.side===0,above=v.side===1;
    const [x,y,w,h]=v.rect;
    const pos={...anchor,width:0,height:0,flexDirection:"row",
      justifyContent:before?"flex-end":above?"center":"flex-start",alignItems:above?"flex-end":"center",
      left:x+w*v.side/2,top:above?y:clamp(y+h/2,height()/2,layout().height-height()/2)};
    const old=motion.moving()?.previous.get(i);
    if (old) {
      const dx=old[0]-x+(old[2]-w)*v.side/2,dy=old[1]-y+(above?0:(old[3]-h)/2);
      const t=motion.progress;
      pos.transform=[{translateX:t.mul(-dx).add(dx)},{translateY:t.mul(-dy).add(dy)}];
    }
    pos.opacity=growth(mark,0,1)??1;
    return pos;
  });
  bindProp(part,"class",()=>q.nodeLabelClass);
  bindProp(part,"style",()=>({flexShrink:0,alignItems:["flex-end","center","flex-start"][node()?.side],...flattenStyle(q.nodeLabelStyle)}));
  function line(value) {
    return ()=>{
      const v=node(),d=at();
      if (!v) return;
      const label=value?q.valueLabel?.(d,v.total):read(q.nodeLabel,d,i);
      const text=createText(String(label??""));
      if (value && q.valueLabelClass) prop(text,"class",q.valueLabelClass);
      prop(text,"style",{flexShrink:0,...flattenStyle(q.nodeLabelStyle),...flattenStyle(value?q.valueLabelStyle:null)});
      return text;
    };
  }
  if ("valueLabel" in q) child(part,line(true),true);
  if ("nodeLabel" in q) child(part,line(false),true);
  insert(box,part);
  return box;
}
export function Sankey(q) {
  const mark=add("sankey",q,(p,q,rows)=>({rows,links:q.links??[]}));
  const root=layer(),p=mark.p;
  hostAttributes(root,q);
  const layout=computed(()=>{
    const m=mark.data();
    return flowLayout(q,m.rows,m.links,p.size());
  });
  const motion=movePoses(p,layout);
  mark.hit=(_,x,y)=>layout()?.nodes.find(n=>boxDistance(n.rect,x,y)===0)?.i??null;
  mark.center=(_,i)=>{
    const v=layout()?.nodes[i];
    if (v?.total>0) {
      const [x,y,w,h]=v.rect;
      return [x+w/2,y+h/2];
    }
  };
  register(mark);
  const links=computed(()=>layout()?Array.from(layout().edges.keys()):[]);
  const nodes=computed(()=>layout()?.nodes.map(n=>n.i)??[]);
  const id=k=>k;
  each(root,()=>q.linkBackgroundClass || q.linkBackgroundStyle?links():[],id,k=>flowCanvas(mark,layout,motion,k,true));
  each(root,links,id,k=>flowCanvas(mark,layout,motion,k,false));
  each(root,nodes,id,i=>flowCanvas(mark,layout,motion,i,false));
  each(root,()=>q.nodeLabel || q.valueLabel?nodes():[],id,i=>flowLabel(mark,layout,motion,i));
  return root;
}
