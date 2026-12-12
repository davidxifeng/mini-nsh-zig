(function (host, spread, insert, effect, signal, draw) {
// Included in the lazy graphics factory. Static path coordinates go straight
// into the native recorder, alongside indices for animated arguments.
const named = {transparent:"#00000000", black:"#000", white:"#fff", red:"#f00",
    green:"#008000", blue:"#00f", yellow:"#ff0", gray:"#808080", magenta:"#f0f", cyan:"#0ff"};
function color(value) {
  if (typeof value === "number") return [(value >> 16 & 255)/255, (value >> 8 & 255)/255, (value & 255)/255, 1];
  if (typeof value !== "string") return;
  let s = value.trim().toLowerCase();
  s = named[s] ?? s;
  if (typeof s !== "string") return;
  if (/^#(?:[a-f0-9]{3,4}|[a-f0-9]{6}|[a-f0-9]{8})$/.test(s)) {
    if (s.length < 6) s = s.replace(/[a-f0-9]/g, c => c+c);
    const n = parseInt(s.slice(1,7),16);
    return [(n>>16)/255, (n>>8&255)/255, (n&255)/255, s.length===9 ? parseInt(s.slice(7),16)/255 : 1];
  }
  const rgb = /^rgba?\(([^)]+)\)$/.exec(s);
  if (rgb) {
    const parts = rgb[1].trim().split(/[,\s/]+/).map((p,i) =>
      Math.max(0, Math.min(1, parseFloat(p)/(p.endsWith("%") ? 100 : i===3 ? 1 : 255))));
    if ((parts.length===3 || parts.length===4) && parts.every(Number.isFinite))
      return [parts[0],parts[1],parts[2],parts[3] ?? 1];
  }
}
class Gradient {
  constructor(kind, args) { this.kind = kind; this.args = args; this.stops = []; }
  addColorStop(at, value) {
    const rgba = color(value);
    if (!(at >= 0 && at <= 1) || !rgba) throw TypeError("Invalid color stop");
    this.stops.push([at, ...rgba]);
    this.stops.sort((a,b) => a[0]-b[0]);
  }
}
function context(ops, size) {
  const stack = [], colors = new Map();
  let state = {fillStyle:"#000000", strokeStyle:"#000000", globalAlpha:1,
    lineWidth:1, lineCap:"butt", lineJoin:"miter", miterLimit:10};
  const cx = {
    canvas: {...size, getContext: id => id === "2d" ? cx : null},
    save() { stack.push({...state}); ops.save(); },
    restore() { if (stack.length) { state = stack.pop(); ops.restore(); } },
    fill(rule) { ops.fill(rule === "evenodd"); },
    clip(rule) { ops.clip(rule === "evenodd"); },
    createLinearGradient(...args) { return new Gradient("linear", args); },
    createRadialGradient(...args) { return new Gradient("radial", args); }
  };
  for (const key of ["beginPath","closePath","moveTo","lineTo","quadraticCurveTo","bezierCurveTo",
      "rect","arc","arcTo","stroke","fillRect","strokeRect","clearRect","translate","scale",
      "rotate","transform","setTransform","resetTransform"]) cx[key] = ops[key].bind(ops);
  for (const key of ["fillStyle","strokeStyle"]) Object.defineProperty(cx,key,{
    get: () => state[key],
    set(v) {
      if (state[key] === v) return;
      if (v instanceof Gradient) {
        ops[v.kind](...v.args);
        for (const stop of v.stops) ops.stop(...stop);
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
  for (const key of ["globalAlpha","lineWidth","miterLimit","lineCap","lineJoin"]) {
    const choices = key === "lineCap" ? ["butt","round","square"] :
      key === "lineJoin" ? ["miter","round","bevel"] : null;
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
function Canvas(props) {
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
      props.draw(context(ops,current), current);
      return {op:"canvas",node,inputs};
    });
  });
  insert(node,props.children);
  return node;
}
return Canvas;
})
