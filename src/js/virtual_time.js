// Only installed for a VM driven by the synchronous UI test scheduler.
// Keep Date's native parsing, arithmetic, prototype and subclass semantics.
const NativeDate = globalThis.Date;
const timeOrigin = NativeDate.UTC(2024, 0, 1);
const monotonic = performance.now;
const wallTime = () => timeOrigin + Math.floor(monotonic());

Object.defineProperty(NativeDate, "now", { value: function now() { return wallTime(); } });
const VirtualDate = new Proxy(NativeDate, {
  apply() { return new NativeDate(wallTime()).toString(); },
  construct(target, args, newTarget) {
    return Reflect.construct(target, args.length ? args : [wallTime()], newTarget);
  },
});
NativeDate.prototype.constructor = VirtualDate;
globalThis.Date = VirtualDate;
globalThis.performance = Object.defineProperty({now: monotonic}, "timeOrigin", {value: timeOrigin, enumerable: true});
