// Lazily installed. Keep WGSL separate from uniform changes so a slider
// update never resends or recompiles the source.
canvas => (function (create, spread, insert, effect, update, bindUniforms, signal, draw, color) {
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

  function gpuView(name, spec) {
    if (typeof name !== "string" || !name || !Array.isArray(spec?.props)
        || spec.props.some(k => typeof k !== "string"))
      throw TypeError("gpuView requires a renderer name and a props array");
    const keys = [...new Set(spec.props)];
    const handlers = Object.create(null);
    const omitted = keys.slice();
    if (spec.events !== undefined) {
      if (!Array.isArray(spec.events)) throw TypeError("gpuView events must be an array");
      for (const event of spec.events) {
        if (typeof event !== "string" || !event) throw TypeError("invalid gpuView event");
        const prop = "on" + event[0].toUpperCase() + event.slice(1);
        handlers[event] = prop;
        omitted.push(prop);
      }
    }
    return props => {
      const node = host(props, omitted);
      if (omitted.length !== keys.length) {
        update(node, 0, name, 1, ([event, data]) => {
          const prop = handlers[event];
          if (prop) props[prop]?.(data);
        });
      } else update(node, 0, name);
      let bound = false;
      bind(node, () => {
        const values = bindUniforms(node, props, bound, keys);
        bound = Array.isArray(values);
        return values;
      });
      insert(node, props.children);
      return node;
    };
  }
  return {Canvas: canvas(host,spread,insert,effect,signal,draw,color), Shader, gpuView};
})
