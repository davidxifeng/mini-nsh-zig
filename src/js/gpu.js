// Lazily installed. Keep WGSL separate from uniform changes so a slider
// update never resends or recompiles the source.
canvas => (function (create, spread, insert, effect, update, bindUniforms, signal, draw, color, webAccess) {
  function host(props, keys) {
    const node = create();
    const descriptors = Object.getOwnPropertyDescriptors(props);
    for (const key of keys) delete descriptors[key];
    spread(node, __nsh_classProps(Object.create(null, descriptors)));
    return node;
  }

  function bind(node, read) {
    let previous;
    effect(() => {
      const values = read();
      const next = JSON.stringify(values);
      if (next !== previous) update(node, Array.isArray(values) ? 4 : 2, next);
      previous = next;
    });
  }

  function Shader(props) {
    const node = host(props, ["source", "uniforms", "paused", "onReady"]);
    let source, version = 0;
    // A frame for a previous source may already be queued on the engine.
    const ready = "onReady" in props ? token => {
      if (token === version) props.onReady?.();
    } : undefined;
    effect(() => {
      const next = props.source;
      if (typeof next !== "string") throw TypeError("Shader requires WGSL source");
      if (source !== next) {
        if (ready) update(node, 1, next, ++version, ready);
        else update(node, 1, next);
      }
      source = next;
    });
    let bound = false;
    bind(node, () => {
      const values = bindUniforms(node, props.uniforms, bound);
      bound = !!values.animated;
      return {...values, paused: props.paused};
    });
    insert(node, props.children);
    return node;
  }

  function component(name, spec, native) {
    const api = native ? "nativeComponent" : "gpuView";
    if (typeof name !== "string" || !name || !Array.isArray(spec?.props)
        || spec.props.some(k => typeof k !== "string"))
      throw TypeError(api + " requires a renderer name and a props array");
    const keys = [...new Set(spec.props)];
    const handlers = Object.create(null);
    const omitted = keys.slice();
    if (native) omitted.push("ref");
    const events = spec.events;
    if (events !== undefined) {
      if (!Array.isArray(events)) throw TypeError(api + " events must be an array");
      for (const event of events) {
        if (typeof event !== "string" || !event) throw TypeError("invalid " + api + " event");
        const prop = "on" + event[0].toUpperCase() + event.slice(1);
        handlers[event] = prop;
        omitted.push(prop);
      }
    }
    const listens = !!events?.length;
    const kind = native ? 5 : 0;
    return props => {
      const node = host(props, omitted);
      if (listens) {
        update(node, kind, name, 1, ([event, data]) => {
          const prop = handlers[event];
          if (prop) props[prop]?.(data);
        });
      } else update(node, kind, name);
      let bound = false;
      bind(node, () => {
        const values = bindUniforms(node, props, bound, keys);
        bound = Array.isArray(values);
        return values;
      });
      if (!native) insert(node, props.children);
      else if ("ref" in props) {
        spread(node, {ref:props.ref}, (name, args) => {
          if (typeof name !== "string") throw TypeError("command expects a name");
          update(node, 6, JSON.stringify([name, args]));
        });
      }
      return node;
    };
  }
  const gpuView = (name, spec) => component(name, spec, false);
  const nativeComponent = (name, spec) => component(name, spec, true);
  const page = nativeComponent("nsh/WebView",{props:["html","src"],events:["error","load"]});
  function WebView(props) {
    const descriptors = Object.getOwnPropertyDescriptors(props);
    const ref = props.ref;
    if (ref) descriptors.ref = {enumerable:true,value:view => {
      if (view) {
        const command = view.command;
        Object.assign(view,{
          reload:() => command("reload"), goBack:() => command("goBack"),
          goForward:() => command("goForward"), stopLoading:() => command("stopLoading"),
          sendInput(input) {
            if (!(webAccess & 2)) return;
            if (input?.type === "click" && Number.isFinite(input.x) && Number.isFinite(input.y))
              command("click",[input.x,input.y]);
            else if (input?.type === "text" && typeof input.text === "string") command("text",input.text);
            else if (input?.type === "key" && ["Enter","Tab","Escape","Backspace"].includes(input.key))
              command("key",input.key);
            else throw TypeError("Invalid WebView input");
          }
        });
      }
      if (ref.set) ref.set(view);
      else ref(view);
    }};
    if (!webAccess && props.onError)
      Promise.resolve().then(() => props.onError?.({code:"ERR_ACCESS_DENIED"}));
    return page(Object.create(null,descriptors));
  }
  return {WebView, Canvas: canvas(host,spread,insert,effect,signal,draw,color), Shader, gpuView, nativeComponent};
})
