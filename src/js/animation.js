// Descriptors cross the bridge once. Sampling and playback use the same Zig drivers.
(function (sample) {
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

  return {Easing};
})
