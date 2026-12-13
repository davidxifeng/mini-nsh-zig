// URL loads share fetch's capability checks, redirect policy and VM lifetime.
// Native submission snapshots the view before returning to user code.
submit => async source => {
  let bytes = source;
  if (typeof source === "string") {
    const response = await fetch(source);
    if (!response.ok) throw Error("registerFont: " + source + ": status " + response.status);
    bytes = new Uint8Array(await response.arrayBuffer());
  }
  return new Promise((resolve,reject) => submit(bytes,(family,error) => {
    if (!error) return resolve({family});
    const e = Error("registerFont: " + (family === "EIO" ? "invalid or unavailable font" : family));
    if (family !== "EIO") e.code = family;
    reject(e);
  }));
}
