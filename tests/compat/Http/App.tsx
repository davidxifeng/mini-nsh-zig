import { host, Image, mount, resource, signal, Text, View } from "nsh";
const base = String(host.params.base);
const status = signal("waiting");
const image = signal<string | undefined>(undefined);
mount(() => <View>
  <Text>{status()}</Text>
  <Image src={image()} style={{width:48,height:24}}
    onLoad={({size}) => status.set("image " + size.width + "x" + size.height)}
    onError={e => status.set(e.message)}/>
</View>);

function check(ok: unknown, name: string) {
  if (!ok) throw Error(name);
}
async function denied(path: string, method = "GET", resource = path) {
  const err = await fetch(base + path, {method}).then(() => null, e => e);
  check(err instanceof TypeError && (err as any).code === "ERR_ACCESS_DENIED" &&
    (err as any).permission === "network" && (err as any).resource === base + resource, "denied " + path);
}
// The server will acknowledge only after bytes have crossed the native
// stream. A buffer-the-entire-body implementation deadlocks here.
async function upload(cancel: boolean) {
  const ctl = new AbortController(), reason = Error("stop upload");
  let pulls = 0, cancelled = 0;
  const part = new Uint8Array(192*1024+3).fill(65);
  const source = new ReadableStream<Uint8Array>({
    async pull(out) {
      if (++pulls === 1) { out.enqueue(part); return; }
      const seen = await fetch(base+"/api/seen");
      check(await seen.text() === "seen", "buffered upload");
      if (cancel) { ctl.abort(reason); return; }
      out.enqueue(new Uint8Array([0,1,255]));
      out.close();
    },
    cancel(why) { check(why === reason, "upload abort reason"); cancelled++; }
  });
  const req = new Request(base+(cancel ? "/stop" : "/upload"), {method:"POST", body:source, duplex:"half", signal:ctl.signal});
  const task = fetch(req);
  if (cancel) check(await task.then(() => false, e => e === reason) && cancelled === 1, "cancel upload");
  else check(await (await task).text() === "uploaded", "chunk order");
  check(req.duplex === "half" && req.bodyUsed && pulls === 2, "stream lifecycle");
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
  let pulls = 0;
  // Suppress producer prefetch so any pull here is an explicit transport read.
  const bytes = new ReadableStream<Uint8Array>({pull(out) {
    pulls++;
    out.enqueue(new Uint8Array([7]));
    out.close();
  }}, {highWaterMark:0});
  const bad = await fetch(base+"/upload", {method:"POST", body:bytes}).catch(e => e);
  check(bad instanceof TypeError && pulls === 0, "duplex required");
  const deniedStream = await fetch(base+"/secret", {method:"POST", duplex:"half", body:bytes}).catch(e => e);
  check(deniedStream.code === "ERR_ACCESS_DENIED" && pulls === 0, "grant before pull");
  const request = new Request(base+"/upload", {method:"POST", duplex:"half", body:bytes});
  const branch = request.clone();
  const [a,b] = await Promise.all([request.bytes(),branch.bytes()]);
  a[0] = 1;
  check(b[0] === 7 && pulls === 1, "independent byte streams");
  check(await fetch(request).then(() => false,e => e instanceof TypeError), "stream reused");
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
  // Superseding a resource must cancel the underlying response, including
  // a read already pending in a parser that has not seen EOF.
  const enabled = signal(true);
  let received!: () => void;
  const started = new Promise<void>(resolve => received = resolve);
  let stopped!: (reason:unknown) => void;
  const ended = new Promise<unknown>(resolve => stopped = resolve);
  const model = resource(enabled, async (_, {signal}) => {
    const reply = await fetch(base + "/api/resource", {signal});
    const source = reply.body!.getReader();
    await source.read();
    received();
    await source.read().catch(stopped);
    return "stale";
  }, {initialValue:"current"});
  await started;
  enabled.set(false);
  const reason = await ended;
  check(reason instanceof Error && reason.name === "AbortError", "pending resource read");
  check(model() === "current" && model.state() === "ready", "resource supersession");

  await upload(false);
  await upload(true);
  const url = base + "/api/image";
  const [size, prefetched] = await Promise.all([Image.getSize(url), Image.prefetch(url)]);
  check(size.width === 48 && size.height === 24 && prefetched === undefined, "image size");
  size.width = 0;
  check((await Image.getSize(url)).width === 48, "cached dimensions");
  image.set(url);
}
test().catch(e => { console.log(String(e)); throw e; });
