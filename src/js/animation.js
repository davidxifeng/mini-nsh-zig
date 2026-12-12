// Descriptors cross the bridge once. Sampling and playback use the same Zig drivers.
(function (sample, submit, cleanup, reduceMotion) {
  function easing(e) {
    if (Array.isArray(e)) return {kind: "bezier", points: e};
    if (e && typeof e === "object") {
      if ("steps" in e) return {kind: "steps", param: e.steps, position: (e.position ?? "end").replace(/^jump-/, "")};
      return {kind: e.curve, mode: e.mode, param: e.param};
    }
    return {kind: e ?? "easeInOut"};
  }

  function mode(e, mode) {
    if (Array.isArray(e)) return mode === "out" ? [1-e[2], 1-e[3], 1-e[0], 1-e[1]] : e;
    if (typeof e === "object") return {...e, mode};
    if (mode === "out" && (e === "easeIn" || e === "easeOut")) return e === "easeIn" ? "easeOut" : "easeIn";
    return e;
  }

  const Easing = {
    linear: "linear", ease: "ease",
    bezier: (x1, y1, x2, y2) => [x1, y1, x2, y2],
    steps: (steps, position) => ({steps, position: position ?? "jump-end"}),
    in: e => mode(e, "in"), out: e => mode(e, "out"), inOut: e => mode(e, "inOut"),
    sample(e, count) {
      return sample(JSON.stringify({easing: easing(e)}), 0, Number.isFinite(count) ? Math.min(3600, Math.max(0, Math.trunc(count))) : 0);
    }
  };
  for (const curve of ["quad", "cubic", "sin", "circle", "exp", "bounce"]) Easing[curve] = {curve, mode: "in"};
  for (const [curve, n] of [["poly", 2], ["elastic", 1], ["back", 1.70158]])
    Easing[curve] = param => ({curve, param: param ?? n, mode: "in"});

  let nextId = 1, nextRequest = 1;
  const send = command => submit(JSON.stringify(command));
  function request(command, result) {
    return new Promise(resolve => submit(JSON.stringify(command), command.token, (value, finished) => {
      resolve(result(value, finished));
    }));
  }
  const numeric = n => {
    if (typeof n === "string") {
      if (n.endsWith("deg")) return parseFloat(n);
      if (n.endsWith("turn")) return parseFloat(n) * 360;
      if (n.endsWith("rad")) return parseFloat(n) * 180 / Math.PI;
    }
    return Number(n);
  };
  const expr = v => v instanceof AnimatedNode ? v._expr : {value: numeric(v)};
  function combine(kind, ...inputs) {
    const n = new AnimatedNode();
    n._expr = {kind, inputs: inputs.map(expr)};
    return n;
  }

  class AnimatedNode {
    constructor(inputs) { this._expr = inputs?.length ? expr(inputs[0]) : {value:0}; }
    valueOf() { return this._expr.value ?? 0; }
    add(n) { return combine("add", this, n); }
    sub(n) { return combine("sub", this, n); }
    mul(n) { return combine("mul", this, n); }
    div(n) { return combine("div", this, n); }
    mod(n) { return combine("mod", this, n); }
    interpolate(config) {
      const {inputRange, outputRange, extrapolate = "extend"} = config;
      if (inputRange.length !== outputRange.length || inputRange.length < 2)
        throw RangeError("interpolation needs matching ranges");
      const n = combine("interpolate", this);
      Object.assign(n._expr, {range: inputRange, output: outputRange.map(numeric),
        left: config.extrapolateLeft ?? extrapolate, right: config.extrapolateRight ?? extrapolate,
        easing: easing(config.easing ?? "linear")});
      return n;
    }
    diffClamp(min, max, options) {
      const entries = this._clamps ??= [];
      const snap = !!options?.snap;
      const prev = entries.find(c => c.min === min && c.max === max && c.snap === snap);
      if (prev) return prev.node;
      const node = combine("diffClamp", this, min, max);
      node._expr.snap = snap;
      entries.push({min,max,snap,node});
      return node;
    }
  }

  class AnimatedValue extends AnimatedNode {
    constructor(value) {
      super();
      const node = nextId++;
      this._expr = {node, value};
      send({op:"create",node,value});
      cleanup(() => send({op:"drop",node}));
    }
    set(value) { this._expr.value = value; send({op:"set",node:this._expr.node,value}); }
    getValue() { return request({op:"read",node:this._expr.node,token:nextRequest++}, value => value); }
    stop() { return request({op:"stop",node:this._expr.node,token:nextRequest++}, value => ({value})); }
    setOffset(value) { send({op:"offset",node:this._expr.node,value}); }
    flattenOffset() { send({op:"flatten",node:this._expr.node}); }
    extractOffset() { send({op:"extract",node:this._expr.node}); }
    timing(toValue, config) { return Animated.timing(this, {...config,toValue}).start(); }
    spring(toValue, config) { return Animated.spring(this, {...config,toValue}).start(); }
    decay(config) { return Animated.decay(this, config).start(); }
    keyframes(keyframes, config) { return Animated.keyframes(this, {...config,keyframes}).start(); }
  }
  function createAnimatedValue(value) { return new AnimatedValue(value ?? 0); }

  function animation(plan) {
    let current = 0, snapshot = 0;
    return {
      _plan:plan,
      start(callback) {
        this.stop();
        current = snapshot = nextRequest++;
        const token = current;
        return request({op:"start",token,plan}, (_,finished) => {
          if (current === token) current = 0;
          const result = {finished};
          if (callback) callback(result);
          return result;
        });
      },
      stop() {
        if (current) send({op:"cancel",token:current});
        current = 0;
      },
      reset() {
        this.stop();
        if (snapshot) send({op:"restore",token:snapshot});
      }
    };
  }
  function driver(kind, c) {
    return {kind, to:c.toValue, duration:c.duration, easing:easing(c.easing),
      stiffness:c.stiffness, damping:c.damping, mass:c.mass, velocity:c.velocity,
      deceleration:c.deceleration, clamp:c.clamp, bounce:c.bounce};
  }
  function play(kind, v, c) {
    if (!(v instanceof AnimatedValue)) throw TypeError("expected AnimatedValue");
    return animation({kind:"drive",node:v._expr.node,delay:c.delay,driver:driver(kind,c)});
  }
  function frames(list) {
    const keys = list.map(item => {
      const k = typeof item === "object" ? item : {value:item};
      return {value:numeric(k.value),offset:k.offset,easing:k.easing ? easing(k.easing) : undefined};
    });
    if (!keys.length) throw RangeError("empty keyframes");
    keys[0].offset ??= 0;
    keys[keys.length-1].offset ??= 1;
    let a = 0;
    for (let i=1; i<keys.length; i++) if (keys[i].offset != null) {
      for (let j=a+1; j<i; j++) keys[j].offset = keys[a].offset + (keys[i].offset-keys[a].offset)*(j-a)/(i-a);
      a = i;
    }
    return keys;
  }
  const Animated = {
    timing: (v,c) => play("timing",v,c),
    spring: (v,c) => play("spring",v,c),
    decay: (v,c) => play("decay",v,c ?? {}),
    sampleSpring: (c,fps) => sample(JSON.stringify(driver("spring",c)),c.from ?? 0,fps ?? 60),
    sampleDecay: (c,fps) => sample(JSON.stringify(driver("decay",c)),c.from ?? 0,fps ?? 60),
    delay: ms => animation({kind:"delay",delay:ms}),
    sequence: list => animation({kind:"sequence",children:list.map(a => a._plan)}),
    parallel: list => animation({kind:"parallel",children:list.map(a => a._plan)}),
    loop: (a,c) => animation({kind:"loop",children:[a._plan],iterations:c?.iterations ?? -1,reset:c?.resetBeforeIteration ?? true}),
    stagger(ms,list,c) {
      const index = c?.from === "last" ? list.length-1 : c?.from === "center" ? (list.length-1)/2 :
        typeof c?.from === "number" ? c.from : 0;
      return Animated.parallel(list.map((a,i) => Animated.sequence([Animated.delay(ms*Math.abs(i-index)),a])));
    },
    keyframes(v,c) {
      return animation({kind:"keys",node:v._expr.node,keys:frames(c.keyframes),delay:c.delay,
        driver:driver("timing",c),iterations:c.iterations === "infinite" ? -1 : c.iterations,
        direction:c.direction === "alternate-reverse" ? "alternateReverse" : c.direction});
    },
    add:(a,b) => a.add(b), subtract:(a,b) => a.sub(b), multiply:(a,b) => a.mul(b),
    divide:(a,b) => a.div(b), modulo:(a,b) => a.mod(b),
    diffClamp:(a,min,max,options) => a.diffClamp(min,max,options)
  };
  const names = new Set(["translateX","translateY","rotate","rotateX","rotateY","scale","scaleX","scaleY","perspective"]);
  function bindStyle(node, style, bound) {
    const channels = [];
    if (style?.opacity instanceof AnimatedNode) channels.push({kind:"opacity",expr:expr(style.opacity)});
    if (Array.isArray(style?.translate)) {
      channels.push({kind:"translateX",expr:expr(style.translate[0])}, {kind:"translateY",expr:expr(style.translate[1])});
    }
    if (Array.isArray(style?.transform)) {
      for (const part of style.transform) {
        for (const kind of Object.keys(part)) if (names.has(kind)) channels.push({kind,expr:expr(part[kind])});
      }
    }
    if (bound || channels.length) send({op:"bind",node,channels});
    return channels.length > 0;
  }
  return {Easing, Animated, AnimatedNode, AnimatedValue, createAnimatedValue, bindStyle};
})
