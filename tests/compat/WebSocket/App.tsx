import { host, mount, signal, Text } from "nsh";
import websocket, {connect, WebSocketConnection} from "websocket";

const base = String(host.params.base);
const status = signal("waiting");
mount(() => <Text>{status()}</Text>);
function check(ok: unknown, why: string) {
  if (!ok) throw Error(why);
}
function throws(fn: () => void, name: string) {
  try { fn(); } catch (e) { check((e as Error).name === name, name); return; }
  throw Error("expected " + name);
}
function failure(p: Promise<unknown>) {
  return p.then(() => {throw Error("expected rejection");}, e => e);
}
async function denied(path: string) {
  const url = base + path;
  const err = await failure(connect(url, {headers:{Authorization:"Bearer fixture"}}));
  check(err.name === "Error" && err.code === "ERR_ACCESS_DENIED" && err.permission === "network" &&
    err.resource === url, "network grant");
  const result = await new Promise<string>(resolve => {
    const ws = new WebSocket(url);
    let value = "";
    ws.onerror = () => { value = "error"; };
    ws.onclose = e => resolve([value,e.code,e.wasClean].join(","));
  });
  check(result === "error,1006,false","global denial");
}
function events() {
  return new Promise<void>((resolve,reject) => {
    const ws = new WebSocket(new URL(base + "/api/echo"), ["alpha","beta"]);
    check(ws.readyState === WebSocket.CONNECTING && ws.binaryType === "blob","connecting");
    throws(() => ws.send("too early"), "InvalidStateError");
    throws(() => ws.close(1234), "InvalidAccessError");
    throws(() => ws.close(1000,"花".repeat(42)), "SyntaxError");
    let index = 0, once = 0;
    ws.onopen = () => {
      check(ws.protocol === "beta" && ws.readyState === ws.OPEN, "protocol " + ws.protocol);
      const bytes = new Uint8Array([9,2,3,9]);
      ws.send("花");
      ws.send(new Blob(["ok"]));
      ws.send(bytes.subarray(1,3));
      bytes.fill(0);
      ws.send("");
      ws.send(new Uint8Array());
      check(ws.bufferedAmount === 7, "buffered bytes");
    };
    check(ws instanceof EventTarget, "event target");
    const stop = new AbortController();
    stop.signal.addEventListener("abort", e => e.stopImmediatePropagation());
    ws.addEventListener("message", () => { once += 10; }, {signal:stop.signal});
    stop.abort();
    ws.addEventListener("message", () => { once++; }, {once:true});
    ws.onmessage = e => {
      check(e instanceof Event && e.target === ws && e.currentTarget === ws && e.isTrusted, "message event");
      const v = e.data;
      switch (index++) {
        case 0: check(v === "花", "text"); break;
        case 1: check(v instanceof Blob && v.size === 2, "blob"); ws.binaryType = "arraybuffer"; break;
        case 2: check(v instanceof ArrayBuffer && new Uint8Array(v).join() === "2,3", "subarray"); break;
        case 3: check(v === "", "empty string"); break;
        case 4:
          check(v instanceof ArrayBuffer && v.byteLength === 0, "empty binary");
          ws.close(3001,"done");
          check(ws.readyState === ws.CLOSING, "closing");
      }
    };
    ws.onerror = e => reject(Error("echo failed " + JSON.stringify(e)));
    ws.onclose = e => {
      if (ws.readyState === ws.CLOSED && e.code === 3001 && e.wasClean && e.reason === "done" &&
          index === 5 && once === 1 && ws.bufferedAmount === 0) resolve();
      else reject(Error("bad close " + [index,once,e.code,e.reason,e.wasClean]));
    };
  });
}
async function test() {
  check(websocket.connect === connect, "default export");
  throws(() => new WebSocket("ftp://example.org"), "SyntaxError");
  throws(() => new WebSocket(base + "#"), "SyntaxError");
  throws(() => new WebSocket(base,["a","a"]), "SyntaxError");
  check(await failure(connect("https://example.org")) instanceof TypeError,"bad scheme");
  check(await failure(connect(base,{headers:{Upgrade:"test"}})) instanceof TypeError,"bad header");
  await denied("/secret");
  if (!host.params.online) {
    await denied("/api/echo");
    status.set("offline");
    return;
  }
  const held = Array.from({length:32}, () => new WebSocket(base+"/api/hold"));
  throws(() => new WebSocket(base+"/api/hold"), "Error");
  const excess = await failure(connect(base+"/api/hold"));
  check(excess.code === "ERR_NSH_QUOTA_EXCEEDED","shared quota");
  await Promise.all(held.map(ws => new Promise<void>(resolve => {
    ws.onclose = () => resolve();
    ws.close();
  })));
  check((await failure(connect(base+"/api/redirect"))).code === "EPROTO", "handshake redirect");
  await events();
  const socket = await connect(base+"/api/pull",{headers:{Cookie:"sid=demo", Authorization:"Bearer fixture"}});
  check(socket instanceof WebSocketConnection && socket.closeCode === null,"connection");
  check((await failure(socket.close(1001))).code === "ERR_OUT_OF_RANGE","invalid close");
  const oversized = await failure(socket.write(new Uint8Array(8 * 1024 * 1024 + 1)));
  check(oversized instanceof RangeError && (oversized as any).code === "ERR_OUT_OF_RANGE", "size limit");
  const reading = socket.read();
  check((await failure(socket.read())) instanceof TypeError,"concurrent read");
  await socket.write("start");
  await socket.write(new Uint8Array([0,1,255]));
  check(await reading === "start","first");
  for (let i = 0; i < 24; i++) check(await socket.read() === String(i),"frame " + i);
  const last = await socket.read();
  check(last instanceof Uint8Array && last.join() === "0,1,255", "binary read");
  check(await socket.read() === null && socket.closeCode === 3002 && socket.closeReason === "bye", "peer close");
  check((await failure(socket.write("late"))).code === "ERR_SOCKET_CLOSED","late write");
  socket.dispose();
  const lost = await connect(base+"/api/drop");
  await lost.write("drop");
  check((await failure(lost.read())).code === "ERR_SOCKET_CLOSED" && lost.closeCode === 1006, "disconnect");
  const recovered = await connect(base+"/api/recover");
  await recovered.close();
  check(await recovered.read() === null, "recovered");
  status.set("socket passed");
}
test().catch(e => { console.log(String(e)); throw e; });
