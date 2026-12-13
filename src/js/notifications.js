// Create listener storage only for VMs that use the notification API.
((send,mode)=>{
  const listeners = new Set(), waiting = [];
  function grant() {
    if (!mode) throw Object.assign(Error("Notifications are not granted"), {
      code:"ERR_ACCESS_DENIED", permission:"notifications", resource:""
    });
  }
  async function permission() {
    grant();
    return mode === 1 ? "unavailable" : send('{"op":"permission"}');
  }
  async function requestPermission() {
    grant();
    return mode === 1 ? "unavailable" : send('{"op":"request"}');
  }
  const fields = new Set(["id","title","body","sound","silent"]);
  async function show(options) {
    grant();
    if (!options || typeof options !== "object" || Object.keys(options).some(k=>!fields.has(k)))
      throw TypeError("Expected notification options");
    const {id,title,body,sound,silent} = options;
    if (typeof id !== "string" || typeof title !== "string" ||
        (body != null && typeof body !== "string") || (sound != null && typeof sound !== "string") ||
        (silent != null && typeof silent !== "boolean")) throw TypeError("Invalid notification field");
    if (!id || !title) throw RangeError("Expected a nonempty notification id and title");
    if (sound?.startsWith("data:") || (sound?.includes("://") && !sound.startsWith("asset:")))
      throw RangeError("Notification sounds must be bundled assets");
    if (mode === 1) return false;
    return await send(JSON.stringify({op:"show",id,title,body:body??"",sound:sound??"",silent:!!silent})) === "shown";
  }
  async function close(id) {
    grant();
    if (typeof id !== "string") throw TypeError("Expected a notification id");
    if (mode === 2) await send(JSON.stringify({op:"close",id}));
  }
  async function closeAll() {
    grant();
    if (mode === 2) await send('{"op":"all"}');
  }
  async function setBadge(count) {
    grant();
    if (typeof count !== "number") throw TypeError("Expected a badge count");
    if (!Number.isInteger(count) || count<0 || count>0xffffffff) throw RangeError("Invalid badge count");
    if (mode === 2) await send(JSON.stringify({op:"badge",count}));
  }
  function post(fn,id) { queueMicrotask(()=>fn({id})); }
  function on(event,fn) {
    grant();
    if (event !== "press" || typeof fn !== "function") throw TypeError("Expected a notification press listener");
    const entry = {fn};
    listeners.add(entry);
    for (const id of waiting) post(fn,id);
    waiting.length = 0;
    return ()=>{listeners.delete(entry)};
  }
  function receive(id) {
    if (listeners.size) for (const item of listeners) post(item.fn,id);
    else waiting.push(id);
  }
  return [permission,requestPermission,show,close,closeAll,setBadge,on,receive];
})
