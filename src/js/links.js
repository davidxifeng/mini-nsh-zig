// One address per VM. A native app has no browser history. Its own
// address writes never become external opens or change notifications.
(() => {
  let address = null;
  const pending = [], open = new Set(), changes = new Set();
  function post(fn,url) { queueMicrotask(()=>fn({url})); }
  function receive(url) {
    address = url;
    if (!open.size) {
      if (pending.length === 16) pending.shift();
      pending.push(url);
    } else for (const entry of open) post(entry.fn,url);
  }
  function on(event,fn) {
    const listeners = event === "open" ? open : event === "change" ? changes : null;
    if (!listeners || typeof fn !== "function") throw TypeError("Invalid UrlScheme listener");
    const entry = {fn};
    listeners.add(entry);
    if (listeners === open && pending.length) {
      for (const url of pending) post(fn,url);
      pending.length = 0;
    }
    return ()=>{ listeners.delete(entry); };
  }
  function setUrl(url,options) {
    if (options != null && typeof options !== "object") throw TypeError("Expected URL options");
    const history = options?.history;
    if (history != null && history !== "push" && history !== "replace") throw TypeError("Invalid URL history");
    address = url;
  }
  return [on,()=>address,setUrl,receive];
})()
