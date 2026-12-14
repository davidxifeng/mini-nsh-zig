import {mount, signal, Text} from "nsh";
const status=signal("pending");
function gate() {
  let done!:()=>void;
  const promise=new Promise<void>(resolve=>{done=resolve;});
  return {done,promise};
}
async function turns() {
  for (let i=0;i<16;i++) await Promise.resolve();
}
async function pressure(prevent:boolean) {
  const events:string[]=[], ac=new AbortController();
  let sent=0;
  const started=gate(), stalled=gate(), cleanup=gate();
  const src=new ReadableStream<number>({
    pull(c){ c.enqueue(++sent); },
    cancel(reason){ events.push("cancel-"+reason); return cleanup.promise; }
  }, {highWaterMark:0});
  const dst=new WritableStream<number>({
    write(n) {
      events.push(String(n));
      if (n===1) {started.done();return stalled.promise;}
    },
    abort(reason){ events.push("abort-"+reason); return cleanup.promise; }
  }, {highWaterMark:3});
  const p=src.pipeTo(dst,{signal:ac.signal,preventAbort:prevent,preventCancel:prevent})
    .then(()=>events.push("resolved"), e=>events.push("reject-"+e));
  await started.promise;
  await turns();
  events.push("sent-"+sent);
  ac.abort("stop");
  await turns();
  events.push("locked-"+(src.locked && dst.locked));
  stalled.done();
  await turns();
  events.push("cleanup-"+(src.locked && dst.locked));
  cleanup.done();
  await p;
  if (src.locked || dst.locked) throw Error("pipe locks");
  if (prevent) {
    const reader=src.getReader(), writer=dst.getWriter();
    await writer.write((await reader.read()).value!);
    reader.releaseLock();
    writer.releaseLock();
  }
  return events.join(",");
}
// Neither a zero high water mark nor a stalled pull should mask closure.
async function shutdown() {
  let end!:()=>void;
  const src=new ReadableStream({start(c){ end=()=>c.close(); }});
  const dst=new WritableStream({}, {highWaterMark:0});
  const pipe=src.pipeTo(dst);
  await turns();
  end();
  await pipe;
  if (src.locked || dst.locked) throw Error("zero credit lock");

  const ac=new AbortController();
  let input!:ReadableStreamDefaultController<number>;
  const pending=new ReadableStream<number>({start(c){input=c;}},{highWaterMark:0});
  const cleanup=Error("abort failed");
  const failed=new WritableStream<number>({abort(){throw cleanup;}});
  const stopped=pending.pipeTo(failed,{signal:ac.signal,preventCancel:true});
  await turns();
  ac.abort("stop");
  if (await stopped.then(()=>true,e=>e!==cleanup) || pending.locked || failed.locked)
    throw Error("cleanup precedence");
  input.enqueue(47);
  const r=pending.getReader();
  if ((await r.read()).value!==47) throw Error("stale read stole data");
  r.releaseLock();
}

async function lastWrite() {
  const received:number[]=[], source=new ReadableStream<number>({
    start(c){ c.enqueue(42); c.close(); }
  });
  const started=gate(), end=gate();
  const dest=new WritableStream<number>({
    write(value){ received.push(value); started.done(); return end.promise; },
    close(){ received.push(-1); }
  });
  const p=source.pipeTo(dest,{preventClose:true});
  await started.promise;
  await turns();
  if (!source.locked || !dest.locked) throw Error("unlocked before last write");
  end.done();
  await p;
  await dest.close();
  if (received.join()!=="42,-1") throw Error("last chunk or preventClose");
}
async function run() {
  const traces=[await pressure(false),await pressure(true)];
  if (traces[0]!=="1,sent-3,locked-true,2,3,abort-stop,cancel-stop,cleanup-true,reject-stop" ||
      traces[1]!=="1,sent-3,locked-true,2,3,reject-stop,cleanup-false,4") throw Error(traces.join("|"));
  await shutdown();
  await lastWrite();
  status.set("pipe lifetimes passed");
}
run().catch(e=>{console.log(String(e));status.set(String(e));});
mount(()=><Text>{status()}</Text>);
