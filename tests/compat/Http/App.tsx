import { host, mount, signal, Text } from "nsh";
const base = String(host.params.base);
const status = signal("waiting");
mount(() => <Text>{status()}</Text>);

function check(ok: unknown, name: string) {
  if (!ok) throw Error(name);
}
async function denied(path: string, method = "GET", resource = path) {
  const err = await fetch(base + path, {method}).then(() => null, e => e);
  check(err instanceof TypeError && (err as any).code === "ERR_ACCESS_DENIED" &&
    (err as any).permission === "network" && (err as any).resource === base + resource, "denied " + path);
}
async function test() {
  await denied("/secret");
  await denied("/api2");
  await denied("/api/ok", "POST");
  if (!host.params.online) {
    await denied("/api/ok");
    status.set("offline");
    return;
  }
  const headers = new Headers([["X-Test", "one"]]);
  headers.append("x-test", "two");
  const echo = await fetch(new Request(base + "/echo", {method:"POST", headers, body:"さくら"}));
  check(echo.status === 201 && echo.headers.get("x-REPLY") === "ok", "echo headers");
  const copy = echo.clone();
  check((await echo.json()).value === "さくら" && echo.bodyUsed, "echo");
  check(await echo.text().then(() => false,e => e instanceof TypeError), "reused body");
  check((await copy.json()).header === "one, two", "clone");
  await denied("/api/deny", "GET", "/secret");
  const manual = await fetch(base + "/api/deny", {redirect:"manual"});
  check(manual.status === 302 && !manual.redirected, "manual");
  const redirected = await fetch(base + "/api/redirect");
  check(redirected.redirected && redirected.url === base + "/api/ok" && await redirected.text() === "yes", "redirect");
  const failed = await fetch(base + "/api/error");
  check(!failed.ok && failed.status === 404 && await failed.text() === "missing", "404");

  // The server cannot finish until JS observes the first bytes.
  const res = await fetch(base + "/api/stream");
  const reader = res.body!.getReader();
  const decoder = new TextDecoder();
  let text = "";
  while (!text.startsWith("start")) {
    const first = await reader.read();
    check(!first.done,"early end");
    text += decoder.decode(first.value,{stream:true});
  }
  check(await (await fetch(base + "/api/release")).text() === "yes","release");
  while (true) {
    const part = await reader.read();
    if (part.done) break;
    text += decoder.decode(part.value,{stream:true});
  }
  reader.releaseLock();
  check(text + decoder.decode() === "start花end" && !res.body!.locked,"stream");
  const big = await (await fetch(base + "/api/big")).bytes();
  check(big.length === 3*1024*1024 && big[big.length-1] === 81,"backpressure");

  const stop = new AbortController();
  const stream = await fetch(base + "/api/abort", {signal:stop.signal});
  const body = stream.body!.getReader();
  check(!(await body.read()).done,"abort start");
  const waiting = body.read();
  stop.signal.dispatchEvent(new Event("abort"));
  check(!stop.signal.aborted, "synthetic abort");
  stop.abort();
  check(await waiting.then(() => false,e => e.name === "AbortError"),"abort body");
  check(await fetch(base + "/api/never",{signal:stop.signal}).then(() => false,e => e === stop.signal.reason),"pre-abort");
  status.set("network passed");
}
test().catch(e => { console.log(String(e)); throw e; });
