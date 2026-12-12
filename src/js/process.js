(function(systemInfo, environment) {
  function nextTick(fn, ...args) {
    if (typeof fn !== "function") throw new TypeError("expected a callback");
    Promise.resolve().then(() => fn(...args));
  }
  function exit(code = 0) {
    if (!Number.isInteger(code) || code < -2147483648 || code > 2147483647) throw new TypeError("invalid exit code");
    if (!systemInfo(6)) throw Object.assign(new Error("process.exit is not granted"),
      {code:"ERR_ACCESS_DENIED", permission:"process", resource:"exit"});
    throw Object.assign(new Error("host has no exit request handler"), {code:"ERR_FEATURE_UNAVAILABLE_ON_PLATFORM"});
  }
  return {
    platform: systemInfo(0), arch: systemInfo(1),
    get dataDir() { return systemInfo(2); },
    get cacheDir() { return systemInfo(5); },
    get env() { return environment(); },
    logFile: null, nextTick, exit
  };
})
