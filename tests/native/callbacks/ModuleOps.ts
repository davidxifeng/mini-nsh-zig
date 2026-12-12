import { Clipboard, host, createText, insert, mount } from "nsh";
import { currentWindow } from "nsh/desktop";
import { Calls, Panel } from "callback-probe";

function check(ok: boolean, message: string) {
  if (!ok) throw new Error(message);
}

async function writes() {
  // Leave one out of 256 pending slots. The second native write fails
  // immediately, before the first write has received its AppKit result.
  if (host.params.quota) {
    for (let i = 0; i < 255; ++i) void Clipboard.writeText("fill");
  }
  let receive!: (value: string) => void;
  const results = new Promise<string>(resolve => { receive = resolve; });
  const sent = await Calls.writes(receive).then(() => true, () => false);
  check(sent === !(host.params.quota || host.params.denied), "write status");
  const pair = await results;
  const value = host.params.denied ? "denied" : await Clipboard.readText();
  insert(1, createText(pair + " " + value));
}

async function run() {
  let threw = false;
  try { Calls.mark("bad" as unknown as number); } catch { threw = true; }
  check(threw, "wrong void argument must throw");
  const bad = Calls.stage("bad" as unknown as number);
  check(await bad.then(() => false, () => true), "wrong value argument must reject");
  check(Calls.mark(1) === undefined, "void must return undefined");
  const next = Calls.stage(2);
  check(Calls.observed() === 0, "main tasks ran inside JS call");
  check(await next === 3, "promise result");
  check(await Calls.reject().then(() => false, e => String(e).includes("native op rejected")), "op rejection");
  check(Calls.observed() === 12, "main tasks out of order " + Calls.observed());
  check(await Calls.abortActions().then(() => false, e => String(e).includes("abort module actions")), "panic must reject");
  Calls.notify();
  const first = Clipboard.writeText("before");
  const writing = Calls.copy("桜 native");
  const reading = Clipboard.readText();
  await first;
  await writing;
  check(await reading === "桜 native", "clipboard command ordering");
  check(Calls.observed() === 12, "panic published a main-thread closure");
  check(await Clipboard.readText() === "桜 native", "desktop command");
  insert(1, createText("module ops passed"));
}
async function threaded(child: boolean, close: () => void) {
  insert(1, createText(child ? "child" : "parent"));
  check(await Calls.isEngineThread(), "module op did not run on an engine thread");
  check(await Calls.stage(child ? 2 : 1) === (child ? 3 : 2), "op result");
  // The platform may still be applying this batch when the promise settles.
  function observe() {
    if (Calls.observed() !== (child ? 12 : 1)) {
      setTimeout(observe, 5);
      return;
    }
    Calls.deferred(result => {
      check(result === "deferred Ok(true) Ok(true)", "threaded " + result);
      if (child) close();
      else Panel.open("Child", "{}");
    });
  }
  observe();
}

if (host.params.child || host.params.threaded) {
  mount(() => {
    const window = currentWindow();
    void threaded(!!host.params.child, () => window.close());
    return null;
  });
} else if (host.params.writes) {
  void writes();
} else if (host.params.deferred) {
  Calls.deferred(result => insert(1, createText(result)));
} else if (host.params.denied) {
  void Calls.copy("denied").then(() => { throw Error("unexpected clipboard access"); }, e => {
    check(String(e).includes("denied"), "wrong error " + String(e));
    insert(1, createText("denied"));
  });
} else {
  void run();
}
