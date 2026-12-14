import {mount, Text, signal} from "nsh";

const status=signal("pending");
function gate() {
  let done!:()=>void, fail!:(reason:unknown)=>void;
  const promise=new Promise<void>((resolve,reject)=>{done=resolve;fail=reject;});
  return {promise,done,fail};
}
async function race(close:boolean, reject:boolean) {
  const trace:string[]=[];
  const started=gate(), flight=gate(), cleanup=gate();
  function observe(label:string,p:Promise<unknown>) {
    return p.then(()=>{trace.push(label);},err=>{trace.push(label+"-"+String(err));});
  }
  const sink=new WritableStream<string>({
    start(c) { c.signal.addEventListener("abort",()=>trace.push("signal")); },
    write() { started.done();return flight.promise; },
    close() { started.done();return flight.promise; },
    abort(reason) { trace.push("sink-"+String(reason)); return cleanup.promise; }
  });
  const w=sink.getWriter();
  const closed=observe("closed",w.closed);
  const inFlight=observe("active",close ? w.close() : w.write("A"));
  await started.promise;
  const queued=close ? undefined : observe("queued",w.write("B"));
  const end=close ? undefined : observe("close",w.close());
  const stop=w.abort("stop");
  const aborted=observe("abort",stop);
  const second=w.abort("again");
  const duplicate=observe(stop===second?"shared":"other",second);
  await Promise.resolve();
  trace.push("settle");
  if (reject) flight.fail("failed"); else flight.done();
  await inFlight;
  trace.push("cleanup");
  cleanup.done();
  await Promise.all([closed,aborted,duplicate,queued,end]);
  if (!close) await w.write("late").then(()=>{throw Error("late write fulfilled");},
    reason=>{if (reason!=="stop") throw Error("lost abort reason");});
  w.releaseLock();
  if (sink.locked) throw Error("leaked lock");
  return trace.join(",");
}
async function rejected(p:Promise<unknown>) {
  try { await p; } catch (e) { if (e instanceof TypeError) return; throw e; }
  throw Error("stale operation fulfilled");
}
async function replaceWriter() {
  let old:WritableStreamDefaultWriter<string>, chunks="";
  const stream=new WritableStream<string>({write(chunk) { chunks+=chunk; }},{
    size(chunk) { if (chunk==="old") old.releaseLock(); return 1; }
  });
  old=stream.getWriter();
  const closed=old.closed;
  await rejected(old.write("old"));
  await rejected(closed);
  const next=stream.getWriter();
  await rejected(old.close());
  await rejected(old.abort());
  await rejected(old.write("stale"));
  await next.write("new");
  await next.close();
  next.releaseLock();
  if (chunks!=="new" || stream.locked) throw Error("writer lifetime");
}
async function run() {
  const rows=[];
  for (const close of [false,true]) for (const reject of [false,true]) rows.push(await race(close,reject));
  const expected=[
    "signal,settle,sink-stop,active,queued-stop,cleanup,closed-stop,abort,other,close-stop",
    "signal,settle,sink-stop,active-failed,queued-stop,cleanup,closed-stop,abort,other,close-stop",
    "signal,settle,closed,active,abort,other,cleanup",
    "signal,settle,closed-stop,active-failed,abort-failed,other-failed,cleanup"
  ];
  for (let i=0;i<rows.length;++i) if (expected[i]!==rows[i]) throw Error(rows[i]);
  await replaceWriter();
  status.set("stream lifetimes passed");
}
run().catch(e=>status.set(String(e)));
mount(()=><Text>{status()}</Text>);
