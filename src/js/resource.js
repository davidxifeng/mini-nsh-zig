(function(signal, memo, effect, cleanup, untracked, batch) {
  "use strict";

  // Only a ticket escapes to the promise. Clearing its callback cuts the
  // link to the owner even when the producer ignores abort and never ends.
  function follow(ticket, result) {
    const then = result?.then;
    if (typeof then !== "function") return ticket.end?.(true,result);
    then.call(result, value => ticket.end?.(true,value), error => ticket.end?.(false,error));
  }

  return function resource(first, second, third) {
    const sourced = typeof second === "function";
    const fetcher = sourced ? second : first;
    const options = sourced ? third : second;
    if (typeof fetcher !== "function") throw TypeError("Expected a resource fetcher");
    const source = sourced && typeof first === "function" ? memo(first) : null;
    let hasValue = options != null && "initialValue" in Object(options);
    const value = signal(hasValue ? options.initialValue : undefined);
    const error = signal(), state = signal(hasValue ? "ready" : "unresolved");
    const trigger = signal(0);
    let refetching = false, active;

    function publish(next) {
      hasValue = true;
      batch(() => {
        value.set(next);
        error.set(undefined);
        if (!active) state.set("ready");
      });
      return next;
    }
    function cancel() {
      const ticket = active;
      if (!ticket) return;
      active = undefined;
      ticket.end = undefined;
      ticket.controller.abort();
    }
    function load(key) {
      const again = refetching;
      refetching = false;
      if (sourced && (key == null || key === false)) {
        state.set(hasValue ? "ready" : "unresolved");
        return;
      }
      const ticket = active = {controller:new AbortController(), end(ok, result) {
        // Settle once, including synchronous thenables that call both arms.
        ticket.end = active = undefined;
        if (ok) publish(result);
        else batch(() => { error.set(result); state.set("errored"); });
      }};
      state.set(hasValue ? "refreshing" : "pending");
      const info = {signal:ticket.controller.signal,refetching:again};
      try { follow(ticket, sourced ? fetcher(key,info) : fetcher(info)); }
      catch (err) { ticket.end?.(false,err); }
    }
    effect(() => {
      trigger();
      const key = source ? source() : first;
      cleanup(cancel);
      untracked(() => load(key));
    });
    const read = () => value();
    read.state = () => state();
    read.loading = () => {
      const s = state();
      return s === "pending" || s === "refreshing";
    };
    read.error = () => error();
    read.refetch = () => { refetching = true; trigger.set(trigger.peek()+1); };
    read.mutate = publish;
    return read;
  };
})
