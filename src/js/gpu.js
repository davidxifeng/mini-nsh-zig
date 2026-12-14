// Lazily installed. Keep WGSL separate from uniform changes so a slider
// update never resends or recompiles the source.
canvas => (function (create, spread, insert, effect, update, bindUniforms, signal, draw, color, webAccess, cleanup, record, prototypes, publishRef) {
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
    const node = host(props, ["source", "uniforms", "paused", "onReady", "onError", "renderScale"]);
    let source, version = 0, settled = false;
    // Frame delivery and refusal are mutually exclusive for a source.
    const result = "onReady" in props || "onError" in props ? (token, refused, payload) => {
      if (token !== version || settled) return;
      settled = true;
      if (refused) props.onError?.(payload ?? {message:"Shader pipeline refused"});
      else props.onReady?.();
    } : undefined;
    if (result) spread(node,{__host(name,payload) {
      if (name !== "onReady" && name !== "onError") return;
      const listens = typeof props[name] === "function";
      if (listens && arguments.length > 1) result(version,name === "onError",payload);
      return listens;
    }});
    effect(() => {
      const next = props.source;
      if (typeof next !== "string") throw TypeError("Shader requires WGSL source");
      if (source !== next) {
        settled = false;
        if (result) update(node, 1, next, ++version, result);
        else update(node, 1, next);
      }
      source = next;
    });
    let bound = false;
    bind(node, () => {
      const values = bindUniforms(node, props.uniforms, bound);
      bound = !!values.animated;
      return {...values, paused: props.paused, renderScale: props.renderScale};
    });
    insert(node, props.children);
    return node;
  }

  const fade = "fn shade(uv:vec2f)->vec4f{return mix(sample_from(uv),sample_to(uv),nsh.progress);}";
  function shaderSurface(props,role) {
    const screen = role >= 3, transition = role === 2 || role === 4;
    const node = screen ? create() : host(props, ["source","uniforms","paused","progress","maxSampleOffset","onReady","value","duration","fallback"]);
    if (screen) spread(node,{style:{position:"absolute",width:0,height:0},pointerEvents:"none"});
    let version = 0, previous, config, source, reads, bound = false;
    let shown;
    const ready = role === 1 && "onReady" in props ? (token,refused) => {
      if (!refused && version === token) props.onReady?.();
    } : undefined;
    effect(()=>{
      let next = props.source;
      let duration = 0;
      if (transition) {
        const value = props.value;
        if (shown != null && value !== shown) duration = props.duration ?? 300;
        shown = value;
        if (!next && props.fallback !== "none") next = fade;
      }
      if (next != null && typeof next !== "string") throw TypeError("Expected WGSL source");
      if (!next) {
        if (source) {
          ++version;
          update(node,8,"");
          if (bound) bindUniforms(node,null,true);
          source = previous = config = undefined;
          bound = false;
        }
        return;
      }
      if (source !== next) {
        if (ready) update(node,1,next,++version,ready);
        else update(node,1,next);
        source = next;
        reads = transition ? /\bsample_to\s*\(/.test(next) : /\bsample_content\s*\(/.test(next);
        config = previous = undefined;
      }
      const overflow = Number.isFinite(props.maxSampleOffset) ? Math.max(0,props.maxSampleOffset) : 0;
      const key = JSON.stringify([role,overflow,reads]);
      if (config !== key) update(node,7,key);
      config = key;
      const values = bindUniforms(node,props.uniforms,bound,undefined,props.progress ?? 0);
      bound = !!values.animated || values.progressSlot != null;
      const data = JSON.stringify({...values,role,overflow,paused:props.paused});
      if (data !== previous) update(node,2,data);
      previous = data;
      if (duration > 0 && Number.isFinite(duration)) update(node,9,String(duration));
    });
    if (!screen) insert(node,props.children);
    return node;
  }

  function ShaderEffect(props) {return shaderSurface(props,1)}
  function ShaderTransition(props) {return shaderSurface(props,2)}
  function ScreenEffect(props) {return shaderSurface(props,3)}
  function ScreenTransition(props) {return shaderSurface(props,4)}

  // Warn even when this backend has no device. A bounded cache keeps
  // diagnostics independent of uniform writes and repeated navigation.
  const programs = new Map();
  function uniformMembers(source) {
    if (programs.has(source)) return programs.get(source);
    // WGSL permits nested block comments. Preserve whitespace between
    // identifiers and only collect identifiers before member colons.
    let code = "", depth = 0, start = 0;
    for (let i = 0; i < source.length; i++) {
      if (!depth && source.startsWith("//",i)) {
        code += source.slice(start,i) + " ";
        i = source.indexOf("\n",i);
        if (i < 0) {start=source.length; break}
        start=i+1;
      } else if (source.startsWith("/*",i)) {
        if (!depth++) code += source.slice(start,i) + " ";
        i++;
      } else if (depth && source.startsWith("*/",i)) {
        if (!--depth) start=i+2;
        i++;
      }
    }
    if (!depth) code += source.slice(start);
    const block = /\bstruct\s+Uniforms\s*\{([^}]*)\}/.exec(code);
    const fields = block ? new Set(Array.from(block[1].matchAll(/([\p{ID_Continue}_]+)\s*:/gu),m=>m[1])) : null;
    if (source.length < 65536) {
      if (programs.size === 16) programs.delete(programs.keys().next().value);
      programs.set(source,fields);
    }
    return fields;
  }
  function navigationShader(node,spec,screen,backwards) {
    if (!spec || typeof spec.source !== "string" || !spec.source) return false;
    const {source,uniforms,duration=350} = spec;
    if (uniforms && backwards !== true) {
      const fields = uniformMembers(source);
      for (const name of Object.keys(uniforms)) if (!fields?.has(name)) {
        const reason = fields ? "`struct Uniforms` has no such member" : "the shader declares no `struct Uniforms`";
        console.warn("the transitionShader of node "+node+": uniform `"+name+"`: "+reason);
      }
    }
    if (backwards == null || !(duration>0) || !Number.isFinite(duration)) return false;
    update(node,10,JSON.stringify([source,screen,backwards ? -duration : duration,
        JSON.stringify({role:screen ? 4 : 2,uniforms})]));
    return true;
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
          if (!prop || typeof props[prop] !== "function") return false;
          props[prop](data);
          return true;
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
  const nativeComponent = (name, spec) => {
    if (name === "nsh/Video" || name === "nsh/WebView") throw TypeError("Reserved native component name");
    return component(name, spec, true);
  };
  const videoEvents = {loadStart:"onLoadStart",load:"onLoad",progress:"onProgress",
    buffer:"onBuffer",end:"onEnd",error:"onError"};
  const playbackKeys = ["src","poster","paused","muted","volume","rate","controls","repeat",
    "progressUpdateInterval","audioSession","ref",...Object.values(videoEvents)];
  function Video(props) {
    const node = host(props,playbackKeys);
    let revision = 0, src, disposed = false;
    const listens = Object.values(videoEvents).some(k => k in props);
    if (listens) update(node,5,"nsh/Video",1,([event,data,version]) => {
      if (disposed || (version !== undefined && version !== revision)) return;
      const key = videoEvents[event];
      if (!key || typeof props[key] !== "function") return false;
      if (event === "loadStart" || event === "end") props[key]();
      else props[key](data);
      return true;
    });
    else update(node,5,"nsh/Video");
    // Compare one coherent snapshot. A volume/rate edit must not seek or
    // reopen a playing item. Ignore callbacks queued by an older source.
    bind(node,() => {
      const next = props.src;
      if (next !== src) { src = next; ++revision; }
      return {playback:{src,revision,poster:props.poster,paused:!!props.paused,
        muted:!!props.muted,volume:props.volume ?? 1,rate:props.rate ?? 1,
        repeat:!!props.repeat,controls:!!props.controls,progressUpdateInterval:props.progressUpdateInterval ?? 250,
        audioSession:props.audioSession ?? "default",progress:"onProgress" in props}};
    });
    cleanup(() => { disposed = true; });
    const ref = props.ref;
    if (ref) spread(node,{ref:view => {
      if (view) view.seek = seconds => {
        if (!disposed && Number.isFinite(seconds)) update(node,6,JSON.stringify(["seek",Math.max(0,seconds)]));
      };
      publishRef(ref,view);
    }});
    return node;
  }
  const page = component("nsh/WebView",{
    props:["document"],
    events:["error","loadStart","navigationStateChange","load","message","download","evaluation"]
  },true);
  const documentKeys = ["src","html","baseUrl","allowOrigin","injectedJavaScript",
    "injectedJavaScriptBeforeContentLoaded","javaScriptEnabled","userAgent","incognito","scrollable","zoomable"];
  function documentOptions(props) {
    const doc = {javaScriptEnabled:true, scrollable:true, zoomable:false, incognito:false};
    for (const key of documentKeys) {
      const value = props[key];
      if (value != null) doc[key] = value;
    }
    if (doc.allowOrigin != null) {
      try {
        const u = new URL(doc.allowOrigin);
        if (!(webAccess & 8) || !/^https?:$/.test(u.protocol) || !u.host || u.username || u.password ||
            u.pathname !== "/" || u.search || u.hash) delete doc.allowOrigin;
        else doc.allowOrigin = u.protocol + "//" + u.host;
      } catch { delete doc.allowOrigin; }
    }
    doc.ios = {allowsBackForwardNavigationGestures:!!props.ios?.allowsBackForwardNavigationGestures};
    return doc;
  }
  function request(options) {
    if (!options || typeof options !== "object") throw TypeError("load expects {src, headers?}");
    const {src,headers} = options;
    if (typeof src !== "string" || !src) throw TypeError("load expects a URL");
    if (headers != null && typeof headers !== "object") throw TypeError("invalid headers");
    const fields = Object.create(null);
    for (const [key,value] of Object.entries(headers ?? {})) {
      if (!/^[!#$%&'*+.^_`|~0-9A-Za-z-]+$/.test(key) || typeof value !== "string" || /[\0\r\n]/.test(value))
        throw TypeError("invalid request header");
      fields[key] = value;
    }
    return {src,headers:fields};
  }
  function webError(code) { return Object.assign(new Error(code),{code}); }
  function WebView(props) {
    const descriptors = Object.getOwnPropertyDescriptors(props);
    for (const key of documentKeys) delete descriptors[key];
    delete descriptors.ios;
    descriptors.document = {enumerable:true,get:() => documentOptions(props)};
    const ref = props.ref;
    let disposed = false, pending, serial = 0;
    function finish({token,value,code}) {
      const task = pending?.get(token);
      if (!task) return;
      pending.delete(token);
      clearTimeout(task.timer);
      if (code) task.reject(webError(code));
      else task.resolve({value});
    }
    descriptors.onEvaluation = {enumerable:true,value:finish};
    cleanup(() => {
      disposed = true;
      if (pending) for (const token of pending.keys()) finish({token,code:"ERR_NSH_WEBVIEW_ABORTED"});
    });
    if (ref) descriptors.ref = {enumerable:true,value:view => {
      if (view) {
        const send = view.command;
        const command = (op,args) => { if (!disposed && webAccess) send(op,args); };
        Object.assign(view,{
          load:options => command("load",request(options)),
          injectJavaScript:script => { if (typeof script === "string") command("injectJavaScript",script); },
          postMessage:data => { if (typeof data === "string") command("postMessage",data); },
          async evaluate(script,options) {
            if (typeof script !== "string" || this !== view) throw TypeError("evaluate expects a script string and a view");
            if (options !== undefined && (!options || typeof options !== "object")) throw TypeError("invalid options");
            let timeout;
            try { timeout = options?.timeout; } catch { throw TypeError("invalid timeout"); }
            if (timeout === undefined) timeout = 30000;
            if (typeof timeout !== "number") throw TypeError("timeout must be a number");
            if (!(timeout > 0 && timeout <= 0xffffffff)) throw RangeError("invalid timeout");
            if (disposed) throw webError("ERR_NSH_WEBVIEW_ABORTED");
            if (!(webAccess & 4)) throw webError("ERR_FEATURE_UNAVAILABLE_ON_PLATFORM");
            const token = ++serial;
            return new Promise((resolve,reject) => {
              pending ??= new Map();
              const timer = setTimeout(() => {
                finish({token,code:"ETIMEDOUT"});
                command("cancelEvaluation",token);
              }, timeout);
              pending.set(token,{resolve,reject,timer});
              try { command("evaluate",{script,token}); }
              catch (error) { clearTimeout(timer); pending.delete(token); reject(error); }
            });
          },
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
      publishRef(ref,view);
    }};
    if (!webAccess && props.onError)
      Promise.resolve().then(() => { if (!disposed) props.onError?.({code:"ERR_ACCESS_DENIED",message:"Web view access denied"}); });
    return page(Object.create(null,descriptors));
  }
  return {Video, WebView, ...canvas(host,spread,insert,effect,signal,draw,color,record,prototypes), Shader, ShaderEffect, ShaderTransition, ScreenEffect, ScreenTransition, navigationShader, gpuView, nativeComponent};
})
