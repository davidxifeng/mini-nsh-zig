import {mount, signal, Text} from "nsh";
const status=signal("pending");
async function replace(enqueue:boolean) {
  let controller!:ReadableByteStreamController;
  const stream=new ReadableStream({type:"bytes",start(c){controller=c;}});
  const old=stream.getReader({mode:"byob"});
  const pending=old.read(new Uint8Array(6).subarray(1),{min:4}).then(()=>"lost", e=>e.name);
  controller.enqueue(new Uint8Array([10]));
  const req=controller.byobRequest!;
  const view=req.view as Uint8Array;
  old.releaseLock();
  const next=stream.getReader({mode:"byob"});
  const received=next.read(new Uint8Array(4),{min:3});
  if (enqueue) controller.enqueue(new Uint8Array([20,30]));
  else {
    view.set([20,30]);
    req.respond(2);
  }
  const value=await received;
  let stale="valid";
  try {req.respondWithNewView(new Uint8Array(1));} catch (e) {stale=(e as Error).name;}
  const result=[await pending, value.value?.join(), req.view===null, view.byteLength, stale];
  await next.cancel();
  next.releaseLock();
  return result.join("/");
}
async function closePartial() {
  let controller!:ReadableByteStreamController;
  const stream=new ReadableStream({type:"bytes",start(c){controller=c;}});
  const reader=stream.getReader({mode:"byob"});
  const pending=reader.read(new Uint16Array(3),{min:2}).then(()=>"resolved",e=>e.name);
  controller.enqueue(new Uint8Array([1]));
  let thrown="ok";
  try { controller.close(); } catch(e) { thrown=(e as Error).name; }
  return [thrown,await pending].join("/");
}
async function closeEmpty() {
  let controller!:ReadableByteStreamController;
  const stream=new ReadableStream({type:"bytes",start(c){controller=c;}});
  const reader=stream.getReader({mode:"byob"});
  let settled=false;
  const pending=reader.read(new Uint8Array(4)).then(r=>{settled=true;return r;});
  const req=controller.byobRequest!;
  controller.close();
  await reader.closed;
  await Promise.resolve();
  await Promise.resolve();
  const before=settled;
  req.respond(0);
  const r=await pending;
  return [before,r.done,r.value?.byteLength,req.view===null].join("/");
}
async function replaceBuffer() {
  let controller!:ReadableByteStreamController;
  const stream=new ReadableStream({type:"bytes",start(c){controller=c;}});
  const reader=stream.getReader({mode:"byob"});
  const pending=reader.read(new Uint8Array(8).subarray(2,6));
  const req=controller.byobRequest!;
  // Both runtimes supply transfer(), while the SDK fixtures target ES2023.
  const original=req.view!.buffer as ArrayBuffer & { transfer():ArrayBuffer };
  const buffer=original.transfer();
  const view=new Uint8Array(buffer,2,2);
  view.set([12,23]);
  req.respondWithNewView(view);
  const {value}=await pending;
  if (value?.join()!=="12,23" || value.byteOffset!==2 || view.byteLength!==0) throw Error("replacement view");
  await reader.cancel();
  reader.releaseLock();
}
async function run() {
  await replaceBuffer();
  const expected="TypeError/10,20,30/true/0/TypeError";
  const results=[await replace(false),await replace(true),await closePartial(),await closeEmpty()];
  if (results[0]!==expected || results[1]!==expected || results[2]!=="TypeError/TypeError" ||
      results[3]!=="false/true/0/true") throw Error(results.join("|"));
  status.set("byte handoff passed");
}
run().catch(e=>{console.log(String(e));status.set(String(e));});
mount(()=><Text>{status()}</Text>);
