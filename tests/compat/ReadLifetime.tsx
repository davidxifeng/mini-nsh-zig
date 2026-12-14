import {mount, signal, Text} from "nsh";

const status=signal("pending");
async function cancelledRead(bytes:boolean) {
  const log:string[]=[];
  let finish!:()=>void;
  const cleanup=new Promise<void>(resolve=>{ finish=resolve; });
  function cancel(reason:unknown) {
    log.push("cancel-"+String(reason));
    return cleanup;
  }
  let c!:ReadableByteStreamController;
  const stream=bytes
    ? new ReadableStream({type:"bytes",start(ctrl){ c=ctrl; },cancel})
    : new ReadableStream<Uint8Array>({cancel});
  const byob=bytes ? stream.getReader({mode:"byob"}) : null;
  const normal=bytes ? null : stream.getReader();
  const reader=byob ?? normal!;
  const closed=reader.closed.then(()=>{ log.push("closed"); });
  function take(id:number) {
    const read=byob ? byob.read(new Uint16Array(4),{min:3}) : normal!.read();
    return read.then(r=>{ log.push(id+"-"+r.done+"-"+String(r.value)); },()=>{log.push("error");});
  }
  const first=take(1), second=take(2);
  if (bytes) c.enqueue(new Uint8Array([1]));
  const request=bytes ? c.byobRequest : null;
  const canceling=reader.cancel("stop").then(()=>{log.push("finished");});
  const again=reader.cancel("again").then(()=>{log.push("again");});
  if (request && request.view!==null) throw Error("cancel kept view");
  await Promise.all([first,second,closed,again]);
  log.push("cleanup");
  finish();
  await canceling;
  reader.releaseLock();
  return log.join(",");
}

async function cancelQueued() {
  let reason="missing";
  const s=new ReadableStream<number>({
    start(c) { c.enqueue(3); c.close(); },
    cancel(value) { reason=String(value); throw Error("cleanup failed"); }
  });
  const r=s.getReader(), pending=r.closed;
  r.releaseLock();
  const released=pending.then(()=>"closed", e=>e.name);
  const cancel=s.cancel("discard").then(()=>"ok", e=>e.message);
  return [await released, await cancel,reason].join(",");
}
async function staleReads() {
  let controller!:ReadableByteStreamController;
  const source=new ReadableStream({type:"bytes", start(c){ controller=c; }});
  const stale=source.getReader({mode:"byob"});
  stale.releaseLock();
  const view=new Uint8Array(8);
  const first=await stale.read(view).then(()=>"ok", e=>e.name);
  const next=source.getReader({mode:"byob"});
  const reason=Error("stopped");
  controller.error(reason);
  const failed=await next.read(view).then(()=>false,e=>e===reason);
  next.releaseLock();
  if (first!=="TypeError" || !failed || view.byteLength!==8) throw Error("stale read detached storage");
}
async function run() {
  await staleReads();
  const results=[await cancelledRead(false),await cancelledRead(true),await cancelQueued()];
  const expected="cancel-stop,closed,1-true-undefined,2-true-undefined,again,cleanup,finished";
  if (results[0]!==expected || results[1]!==expected || results[2]!=="TypeError,cleanup failed,discard")
    throw Error(results.join("|"));
  status.set("read lifetimes passed");
}
run().catch(e=>{console.log(String(e));status.set(String(e));});
mount(()=><Text>{status()}</Text>);
