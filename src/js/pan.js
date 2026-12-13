// Lazy per-VM factory. The responder arbitration stays in core/touch.zig.
// One mutable state per instance, also for apps invoking handlers directly.
(() => {
  let serial = 0;
  return function create(config) {
    const state = {stateID:++serial,x0:0,y0:0,moveX:0,moveY:0,dx:0,dy:0,vx:0,vy:0,numberActiveTouches:0};
    let t = 0, count = 0, lastX = 0, lastY = 0;
    function sample(event, phase) {
      const list = event.touches;
      const n = Array.isArray(list) ? list.length : 0;
      if (n > 1048576) throw RangeError("Too many touches");
      const time = Number(event.timestamp) || 0;
      // Start capture initializes only the first finger. A grant starts
      // from its own centroid, independent of pre-grant movement.
      state.numberActiveTouches = n;
      if (phase === 1 && n !== 1) return;
      if (!phase && t === time && count === n) return;
      let x = 0, y = 0;
      for (let i = 0; i < n; ++i) {
        const point = list[i];
        x += Number(point?.pageX) || 0;
        y += Number(point?.pageY) || 0;
      }
      if (n) { x /= n; y /= n; }
      if (phase) {
        state.x0 = x; state.y0 = y;
        state.dx = state.dy = state.vx = state.vy = 0;
      } else if (!n) {
        // Keep the last position and velocity for release.
        count = 0; t = time;
        return;
      } else if (count === n) {
        const scale = 700 / Math.max(1,time-t);
        state.dx += x-lastX; state.dy += y-lastY;
        state.vx = state.vx*.3 + (x-lastX)*scale;
        state.vy = state.vy*.3 + (y-lastY)*scale;
      }
      count = n; t = time;
      state.moveX = lastX = x;
      state.moveY = lastY = y;
    }
    function call(key,e,fallback) {
      const fn = config[key];
      return typeof fn === "function" ? fn(e,state) : fallback;
    }
    function finish(key,e) {
      try { return call(key,e); }
      finally { state.stateID = ++serial; }
    }
    return {panHandlers:{
      onStartShouldSetResponderCapture(e) {
        sample(e,1);
        return call("onStartShouldSetPanResponderCapture",e,false);
      },
      onStartShouldSetResponder(e) { return call("onStartShouldSetPanResponder",e,false); },
      onMoveShouldSetResponderCapture(e) {
        sample(e,0);
        return call("onMoveShouldSetPanResponderCapture",e,false);
      },
      onMoveShouldSetResponder(e) {
        sample(e,0);
        return call("onMoveShouldSetPanResponder",e,false);
      },
      onResponderGrant(e) {
        sample(e,2);
        call("onPanResponderGrant",e);
        return call("onShouldBlockNativeResponder",e,true);
      },
      onResponderReject(e) { return call("onPanResponderReject",e); },
      onResponderStart(e) { sample(e,0); return call("onPanResponderStart",e); },
      onResponderMove(e) { sample(e,0); return call("onPanResponderMove",e); },
      onResponderEnd(e) { sample(e,0); return call("onPanResponderEnd",e); },
      onResponderRelease(e) { return finish("onPanResponderRelease",e); },
      onResponderTerminate(e) { return finish("onPanResponderTerminate",e); },
      onResponderTerminationRequest(e) { return call("onPanResponderTerminationRequest",e,true); }
    }};
  };
})()
