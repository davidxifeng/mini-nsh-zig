(function (host, spread, insert, effect, signal, draw, color, record, prototypes) {
// Included in the lazy graphics factory. Static path coordinates go straight
// into the native recorder, alongside indices for animated arguments.
const paths = new WeakMap();
const gradients = new WeakMap();
const pathMethods = ["closePath","moveTo","lineTo","quadraticCurveTo","bezierCurveTo","rect","arc","arcTo"];
for (const name of pathMethods) {
  prototypes.Path2D[name] = function(...args) { paths.get(this)[name](...args); };
}
// Keep the six-number recorder layout for the common operations.
function ellipse(ops,x,y,rx,ry,rotation,start,end,ccw=false) {
  ops.ellipse(x,y,rx,ry,rotation);
  ops.angles(start,end,!!ccw);
}
prototypes.Path2D.ellipse = function(...args) { ellipse(paths.get(this), ...args); };
function roundRect(ops,x,y,w,h,radii) {
  const [a=0,b=a,c=a,d=b] = Array.isArray(radii) ? radii : [radii];
  ops.roundRect(x,y,w,h);
  ops.radii(a,b,c,d);
}
prototypes.Path2D.roundRect = function(...args) { roundRect(paths.get(this), ...args); };
prototypes.Path2D.addPath = function(path) {
  if (paths.has(path)) paths.get(this).append(paths.get(path));
};
function makePath(source) {
  const obj = Object.create(prototypes.Path2D);
  const ops = record(source);
  paths.set(obj,ops);
  if (paths.has(source)) ops.append(paths.get(source));
  return obj;
}
function gradient(kind, args) {
  const obj = Object.create(prototypes.CanvasGradient);
  gradients.set(obj, {kind,args,stops:[]});
  return obj;
}
prototypes.CanvasGradient.addColorStop = function(at,value) {
  const rgba = color(value);
  if (!(at >= 0 && at <= 1) || !rgba) throw TypeError("Invalid color stop");
  const {stops} = gradients.get(this);
  stops.push([at, ...rgba]);
  stops.sort((a,b) => a[0]-b[0]);
};
function context(ops, size) {
  const stack = [], colors = new Map();
  let images;
  let state = {fillStyle:"#000000", strokeStyle:"#000000", globalAlpha:1,
    font:"10px sans-serif", textAlign:"start", textBaseline:"alphabetic",
    lineWidth:1, lineDash:[], lineDashOffset:0, lineCap:"butt", lineJoin:"miter", miterLimit:10};
  const cx = {
    canvas: {...size, getContext: id => id === "2d" ? cx : null},
    save() { stack.push({...state}); ops.save(); },
    restore() { if (stack.length) { state = stack.pop(); ops.restore(); } },
    setLineDash(segments) {
      const d = Array.from(segments,Number);
      if (d.some(x => !Number.isFinite(Math.fround(x)) || x < 0)) return;
      state.lineDash = d;
      ops.setLineDash(d.length);
      for (const x of d) ops.dash(x);
    },
    getLineDash() {
      const d = state.lineDash;
      return d.length % 2 ? d.concat(d) : d.slice();
    },
    set font(v) { if (v !== state.font && typeof v==="string" && ops.font(v)) state.font=v; },
    get font() { return state.font; },
    measureText(text) { return ops.measure(String(text),state.font); },
    drawImage(image,...args) {
      const url = typeof image === "string" ? image : image?.url;
      if (!url || typeof url !== "string") return;
      let id = images?.get(url);
      if (!id) {
        images ??= new Map();
        id = images.size + 1;
        const data = /^data:image\/[^;,]{1,64};base64,/i.exec(url);
        if (!ops.bitmap(id,!!data,data ? url.slice(data[0].length) : url)) return;
        images.set(url,id);
      }
      // Mode 1 has a source rectangle. A negative mode carries the file
      // density for natural dimensions when no asset metadata was supplied.
      if (args.length >= 8) {
        ops.drawImage(id,args[4],args[5],args[6],args[7],1);
        ops.crop(args[0],args[1],args[2],args[3]);
      } else if (args.length >= 4) {
        ops.drawImage(id,args[0],args[1],args[2],args[3],0);
      } else {
        const [x=0,y=0] = args, size = image.size;
        if (size) ops.drawImage(id,x,y,size.width,size.height,0);
        else ops.drawImage(id,x,y,0,0,-Number(/@([1-9]\d*)x\.[^/.?]+(?:\?|$)/.exec(url)?.[1] || 1));
      }
    },
    fillText(text,x,y,maxWidth=-1) { ops.fillText(x,y,maxWidth,String(text)); },
    strokeText(text,x,y,maxWidth=-1) { ops.strokeText(x,y,maxWidth,String(text)); },
    fill(path,rule) {
      if (paths.has(path)) ops.append(paths.get(path),1,rule === "evenodd");
      else ops.fill(path === "evenodd" || rule === "evenodd");
    },
    stroke(path) {
      if (paths.has(path)) ops.append(paths.get(path),2);
      else ops.stroke();
    },
    clip(path,rule) {
      if (paths.has(path)) ops.append(paths.get(path),3,rule === "evenodd");
      else ops.clip(path === "evenodd" || rule === "evenodd");
    },
    isPointInPath(a,b,c,d) {
      return paths.has(a) ? ops.hit(paths.get(a),b,c,false,d==="evenodd") : ops.hit(undefined,a,b,false,c==="evenodd");
    },
    isPointInStroke(a,b,c) {
      return paths.has(a) ? ops.hit(paths.get(a),b,c,true,false) : ops.hit(undefined,a,b,true,false);
    },
    ellipse(...args) { ellipse(ops, ...args); },
    createConicGradient(...args) { return gradient("conic",args); },
    roundRect(...args) { roundRect(ops, ...args); },
    createLinearGradient(...args) { return gradient("linear", args); },
    createRadialGradient(...args) { return gradient("radial", args); }
  };
  Object.setPrototypeOf(cx,prototypes.CanvasRenderingContext2D);
  for (const key of [...pathMethods,"beginPath","fillRect","strokeRect","clearRect","translate","scale",
      "rotate","transform","setTransform","resetTransform"]) cx[key] = ops[key].bind(ops);
  for (const key of ["fillStyle","strokeStyle"]) Object.defineProperty(cx,key,{
    get: () => state[key],
    set(v) {
      if (state[key] === v) return;
      if (gradients.has(v)) {
        const g = gradients.get(v);
        ops[g.kind](...g.args);
        for (const stop of g.stops) ops.stop(...stop);
        ops.gradient(key === "strokeStyle");
      } else {
        let rgba = colors.get(v);
        if (!rgba) {
          rgba = color(v);
          if (!rgba) return;
          colors.set(v, rgba);
        }
        ops[key === "fillStyle" ? "fillColor" : "strokeColor"](...rgba);
      }
      state[key] = v;
    }
  });
  for (const key of ["globalAlpha","lineWidth","lineDashOffset","miterLimit","lineCap","lineJoin","textAlign","textBaseline"]) {
    const choices = key === "lineCap" ? ["butt","round","square"] :
      key === "lineJoin" ? ["miter","round","bevel"] :
      key === "textAlign" ? ["start","end","left","center","right"] :
      key === "textBaseline" ? ["alphabetic","top","hanging","middle","ideographic","bottom"] : null;
    Object.defineProperty(cx,key,{
      get: () => state[key],
      set(v) {
        if (v === state[key]) return;
        const n = choices ? choices.indexOf(v) : v;
        if (choices && n < 0) return;
        ops[key === "globalAlpha" ? "alpha" : key](n);
        state[key] = v;
      }
    });
  }
  return cx;
}
function Canvas(props) { return mountCanvas(props,false); }
function plotCanvas(props) { return mountCanvas(props,true); }
function mountCanvas(props,plot) {
  const node = host(props, ["draw","onLayout"]);
  const size = signal(null);
  let width, height;
  spread(node,{onLayout(e) {
    const s = e.bounds.size;
    if (s.width !== width || s.height !== height) {
      width = s.width; height = s.height;
      size.set({width,height});
    }
    props.onLayout?.(e);
  }});
  effect(() => {
    const current = size();
    if (!current) return;
    draw((ops,inputs) => {
      const cx = context(ops,current);
      if (plot) props.draw(cx,current,ops);
      else props.draw(cx,current);
      return {op:"canvas",node,inputs};
    });
  });
  insert(node,props.children);
  return node;
}
const offscreens = new WeakMap();
function makeOffscreen(width,height) {
  width = Number(width);
  height = Number(height);
  if (!Number.isFinite(width) || !Number.isFinite(height) || width<0 || height<0) throw TypeError("Invalid canvas dimensions");
  const obj = Object.create(prototypes.OffscreenCanvas);
  Object.defineProperties(obj,{
    width:{value:Math.trunc(width),enumerable:true},
    height:{value:Math.trunc(height),enumerable:true}
  });
  offscreens.set(obj,{});
  return obj;
}
prototypes.OffscreenCanvas.getContext = function(name) {
  const state = offscreens.get(this);
  if (!state) throw TypeError("Illegal invocation");
  if (name !== "2d") return null;
  if (!state.cx) state.cx = context(state.ops ??= record(), {width:this.width,height:this.height});
  return state.cx;
};
prototypes.OffscreenCanvas.convertToBlob = function(options) {
  return new Promise((resolve,reject) => {
    const state = offscreens.get(this);
    if (!state) throw TypeError("Illegal invocation");
    // PNG is also the fallback for any unrecognized MIME type.
    const type = options?.type;
    if (type !== undefined) String(type);
    const scale = options?.scale;
    (state.ops ??= record()).render(this.width,this.height,scale,result=>{
      if (typeof result === "string") {
        reject(result==="RangeError" ? RangeError("Canvas size and scale must be positive") :
          Object.assign(Error("Canvas render failed"),{code:result}));
      } else {
        try { resolve(new Blob([result],{type:"image/png"})); }
        catch (e) { reject(e); }
      }
    });
  });
};
return {Canvas, plotCanvas, makePath, makeOffscreen};
})
