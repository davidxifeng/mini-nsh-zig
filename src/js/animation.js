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
      frameRate:Number.isFinite(c.frameRate) && c.frameRate > 0 ? c.frameRate : undefined,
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
    parallel: (list,c) => animation({kind:"parallel",stopTogether:c?.stopTogether ?? true,children:list.map(a => a._plan)}),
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
  // Public preset data is materialized only when a caller uses that motion.
  const motions = {};
  function preset(name, kind, duration, easing, tracks, alternate = false) {
    Object.defineProperty(motions, name, {enumerable:true, configurable:true, get() {
      const keyframes = {};
      for (const [key, points] of Object.entries(tracks)) {
        const values = [];
        for (let i=0; i<points.length; i+=2) values.push({offset:points[i],value:points[i+1]});
        keyframes[key] = values;
      }
      const value = {kind, duration, easing, keyframes, iterations:kind === "loop" ? "infinite" : 1,
        direction:alternate ? "alternate" : "normal"};
      Object.defineProperty(motions, name, {value, enumerable:true});
      return value;
    }});
  }
  const expo = [0.16,1,0.3,1], quart = [0.5,0,0.75,0], sine = [0.37,0,0.63,1];
  const show = [0,0,1,1], hide = [0,1,1,0];
  preset("fadeIn","enter",300,"easeOut",{opacity:show});
  preset("fadeOut","exit",250,"easeIn",{opacity:hide});
  for (const [edge,key,value] of [["Up","translateY",-24],["Down","translateY",24],["Left","translateX",-24],["Right","translateX",24]]) {
    preset("fadeIn"+edge,"enter",450,expo,{opacity:show,[key]:[0,key === "translateY" ? -value : value,1,0]});
    preset("fadeOut"+edge,"exit",300,quart,{opacity:hide,[key]:[0,0,1,value]});
  }
  for (const axis of ["X","Y"]) preset("flipIn"+axis,"enter",600,"easeOut",{
    opacity:[0,0,.6,1,1,1],["rotate"+axis]:[0,90,.4,-20,.6,10,.8,-5,1,0]});
  for (const [edge,n] of [["Up",-64],["Down",64]]) {
    preset("slideIn"+edge,"enter",400,expo,{translateY:[0,-n,1,0]});
    preset("slideOut"+edge,"exit",300,quart,{translateY:[0,0,1,n]});
  }
  preset("zoomIn","enter",350,expo,{opacity:show,scale:[0,.9,1,1]});
  preset("zoomOut","exit",250,quart,{opacity:hide,scale:[0,1,1,.9]});
  preset("popIn","enter",450,[.34,1.56,.64,1],{opacity:[0,0,.4,1,1,1],scale:[0,.5,1,1]});
  preset("popOut","exit",300,"easeIn",{opacity:[0,1,.3,1,1,0],scale:[0,1,.3,1.08,1,.5]});
  preset("bounceIn","enter",650,[.215,.61,.355,1],{opacity:[0,0,.6,1,1,1],scale:[0,.3,.2,1.1,.4,.9,.6,1.03,.8,.97,1,1]});
  const attention = (name,ms,tracks) => preset(name,"attention",ms,"easeInOut",tracks);
  attention("shake",500,{translateX:[0,0,.1,-8,.3,8,.5,-8,.7,8,.9,-4,1,0]});
  attention("headShake",800,{translateX:[0,0,.065,-6,.185,5,.315,-3,.435,2,.5,0,1,0],rotateY:[0,0,.065,-9,.185,7,.315,-5,.435,3,.5,0,1,0]});
  attention("wiggle",600,{rotate:[0,0,.15,-6,.3,6,.45,-4,.6,4,.75,-2,1,0]});
  attention("swing",900,{rotate:[0,0,.2,15,.4,-10,.6,5,.8,-5,1,0]});
  attention("pulse",500,{scale:[0,1,.5,1.06,1,1]});
  attention("heartbeat",900,{scale:[0,1,.14,1.25,.28,1,.42,1.25,.7,1,1,1]});
  attention("rubberBand",800,{scaleX:[0,1,.3,1.25,.4,.75,.5,1.15,.65,.95,.75,1.05,1,1],
    scaleY:[0,1,.3,.75,.4,1.25,.5,.85,.65,1.05,.75,.95,1,1]});
  attention("jello",800,{scaleX:[0,1,.2,1.12,.4,.92,.6,1.05,.8,.98,1,1],scaleY:[0,1,.2,.88,.4,1.08,.6,.95,.8,1.02,1,1]});
  attention("tada",900,{scale:[0,1,.1,.9,.2,.9,.3,1.1,.9,1.1,1,1],
    rotate:[0,0,.1,-3,.2,-3,.3,3,.4,-3,.5,3,.6,-3,.7,3,.8,-3,.9,3,1,0]});
  attention("jump",700,{translateY:[0,0,.4,-18,.55,-18,.8,0,1,0],scaleY:[0,1,.15,.9,.4,1.05,.8,.92,1,1]});
  preset("flash","attention",800,"linear",{opacity:[0,1,.25,0,.5,1,.75,0,1,1]});
  preset("spin","loop",1000,"linear",{rotate:[0,0,1,360]});
  preset("float","loop",1500,sine,{translateY:[0,0,1,-8]},true);
  preset("breathe","loop",1800,sine,{scale:[0,1,1,1.05],opacity:[0,1,1,.8]},true);
  preset("sway","loop",1600,sine,{rotate:[0,-4,1,4]},true);
  preset("bob","loop",1000,"linear",{translateY:[0,0,.5,-12,1,0]});
  preset("glow","loop",2000,[.4,0,.6,1],{opacity:[0,1,.5,.5,1,1]});

  const rest = {opacity:1,translateX:0,translateY:0,rotate:0,rotateX:0,rotateY:0,scale:1,scaleX:1,scaleY:1};
  function resolve(spec,options) {
    const config = typeof spec === "string" ? motions[spec] : spec;
    if (!config?.keyframes) throw TypeError("invalid motion");
    let tracks = config.keyframes;
    if (Array.isArray(tracks)) {
      const byName = {};
      for (const frame of tracks) for (const key of Object.keys(rest)) {
        if (frame[key] !== undefined) (byName[key] ??= []).push({value:frame[key],offset:frame.offset,easing:frame.easing});
      }
      tracks = byName;
    }
    return {...config,...options,keyframes:tracks};
  }
  function endpoint(c, list, end) {
    let reverse = c.direction === "reverse" || c.direction === "alternate-reverse";
    if (end && c.direction?.startsWith("alternate") && typeof c.iterations === "number" && c.iterations % 2 === 0) reverse = !reverse;
    const key = list[reverse !== end ? list.length-1 : 0];
    return numeric(key.value ?? key);
  }
  function createMotion(options) {
    const start = options?.enter ? resolve(options.enter, options) : undefined;
    const m = {};
    for (const key of Object.keys(rest)) {
      const list = start?.keyframes[key];
      m[key] = createAnimatedValue(list?.length ? endpoint(start,list,false) : options?.initial?.[key] ?? rest[key]);
    }
    m.transform = [{translateX:m.translateX},{translateY:m.translateY},{rotate:m.rotate},{rotateX:m.rotateX},
      {rotateY:m.rotateY},{scaleX:m.scale.mul(m.scaleX)},{scaleY:m.scale.mul(m.scaleY)}];
    m.style = {opacity:m.opacity,transform:m.transform};
    m.animation = (spec,overrides) => {
      const config = resolve(spec,overrides);
      const reduced = !config.ignoreReduceMotion && reduceMotion();
      const parts = [];
      for (const [name,list] of Object.entries(config.keyframes)) {
        if (!Object.hasOwn(rest,name) || !list.length) continue;
        const toValue = endpoint(config,list,true);
        if (reduced) parts.push(Animated.timing(m[name],{toValue,duration:0}));
        else if (config.spring) parts.push(Animated.spring(m[name],{...config.spring,toValue,delay:config.delay,frameRate:config.frameRate}));
        else parts.push(Animated.keyframes(m[name],{...config,keyframes:list}));
      }
      return Animated.parallel(parts);
    };
    m.play = (spec,overrides) => m.animation(spec,overrides).start();
    m.stop = () => { for (const key of Object.keys(rest)) send({op:"stop",node:m[key]._expr.node}); };
    m.reset = () => { for (const key of Object.keys(rest)) m[key].set(rest[key]); };
    if (start) m.play(start);
    return m;
  }

  function create(duration, type = "easeInEaseOut", property = "opacity") {
    return {duration, create:{type,property}, update:{type}, delete:{type,property}};
  }
  const Presets = {easeInEaseOut:create(300), linear:create(500,"linear"),
    spring:{...create(700,"linear"),update:{type:"spring",springDamping:0.4}}};
  function phase(part, duration) {
    if (!part) return undefined;
    duration = Math.max(0, part.duration ?? duration ?? 300);
    const result = {delay:Math.max(0,part.delay ?? 0),scale:part.property === "scaleXY" || part.property === "scale"};
    if (part.type === "spring") {
      let {stiffness,damping,mass} = part;
      if (stiffness == null && damping == null && mass == null) {
        const ratio = Math.min(1,Math.max(.01,part.springDamping ?? .7));
        const omega = 6908 / (Math.max(1,duration) * ratio);
        stiffness = omega*omega;
        damping = 2*ratio*omega;
        mass = 1;
        result.fitted = true;
      }
      result.driver = {kind:"spring",to:1,stiffness,damping,mass,duration};
    } else {
      const curve = part.type === "bezier" ? part.bezier :
        ["easeIn","easeOut","linear"].includes(part.type) ? part.type : "easeInOut";
      result.driver = {to:1,duration,easing:easing(curve)};
    }
    return result;
  }
  function configure(config, onEnd, node) {
    const token = typeof onEnd === "function" ? nextRequest++ : 0;
    const layout = {};
    for (const key of ["create","update","delete"]) layout[key] = phase(config[key],config.duration);
    submit(JSON.stringify({op:"layout",node,token,layout}),token,token ? () => onEnd() : undefined);
  }
  const LayoutAnimation = {
    create, Presets, Properties:{opacity:"opacity",scaleXY:"scaleXY"},
    Types:Object.fromEntries(["easeInEaseOut","easeIn","easeOut","linear","spring","keyboard","bezier"].map(k => [k,k])),
    configureNext(config,onEnd) { configure(config,onEnd,0); },
    linear: fn => configure(Presets.linear,fn,0),
    easeInEaseOut: fn => configure(Presets.easeInEaseOut,fn,0),
    spring: fn => configure(Presets.spring,fn,0)
  };
  function animateLayout(options) { configure({update:options ?? {}},undefined,this.id); }

  const names = new Set(["translateX","translateY","rotate","rotateX","rotateY","scale","scaleX","scaleY","perspective","skewX","skewY"]);
  function bindStyle(node, style, bound) {
    const channels = [];
    if (style?.opacity instanceof AnimatedNode) channels.push({kind:"opacity",expr:expr(style.opacity)});
    // Static steps live in the mounted transform. Only changing values
    // enter the animation graph, in exactly the same CSS property order.
    function animated(kind,value) {
      if (value instanceof AnimatedNode) channels.push({kind,expr:expr(value)});
    }
    if (Array.isArray(style?.translate)) {
      animated("translateX",style.translate[0]);
      animated("translateY",style.translate[1]);
    } else animated("translateX",style?.translate);
    animated("rotate",style?.rotate);
    if (Array.isArray(style?.scale)) {
      animated("scaleX",style.scale[0]);
      animated("scaleY",style.scale[1]);
    } else animated("scale",style?.scale);
    if (Array.isArray(style?.transform)) {
      for (const part of style.transform.slice(0,16)) {
        if (!part) continue;
        for (const kind of Object.keys(part)) {
          const key=kind==="rotateZ" ? "rotate" : kind;
          if (names.has(key)) animated(key,part[kind]);
        }
      }
    }
    if (bound || channels.length) send({op:"bind",node,channels});
    return channels.length > 0;
  }
  // Shaders and renderer props use the same native timeline. Only the
  // binding changes cross JS. Subsequent samples travel as packed floats.
  function bindUniforms(node, values, bound, rendererKeys, progress) {
    const uniforms = Object.create(null);
    let animated, inputs;
    for (const key of rendererKeys ?? Object.keys(values ?? {})) {
      const v = values[key];
      if (v instanceof AnimatedNode) {
        inputs ??= [];
        if (rendererKeys) (animated ??= []).push(key);
        else {
          (animated ??= Object.create(null))[key] = inputs.length;
          uniforms[key] = Number(v);
        }
        inputs.push(expr(v));
      } else uniforms[key] = v;
    }
    let progressSlot;
    if (progress instanceof AnimatedNode) {
      inputs ??= [];
      progressSlot = inputs.length;
      inputs.push(expr(progress));
      progress = Number(progress);
    }
    if (bound || inputs) send({op:"uniforms",node,inputs:inputs ?? []});
    if (progress != null) return {uniforms,animated,progress,progressSlot};
    if (rendererKeys) return inputs ? [uniforms, animated] : uniforms;
    return inputs ? {uniforms, animated} : {uniforms};
  }
  return {bindUniforms, Easing, Animated, AnimatedNode, AnimatedValue, createAnimatedValue, bindStyle, motions, createMotion, LayoutAnimation, animateLayout};
})
