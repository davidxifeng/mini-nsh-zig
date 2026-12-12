(function (host, spread, insert, effect, signal, draw, color) {
// Included in the lazy graphics factory. Static path coordinates go straight
// into the native recorder, alongside indices for animated arguments.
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
