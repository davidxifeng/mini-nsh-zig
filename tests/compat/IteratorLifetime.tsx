import {mount,Text,signal} from "nsh";

const status=signal("pending");
async function queuedReturn(preventCancel:boolean) {
  let c!:ReadableStreamDefaultController<number>, cancelled:unknown;
  const stream=new ReadableStream<number>({
    start(controller) { c=controller; },
    cancel(reason) { cancelled=reason; }
  },{highWaterMark:0});
  const it=stream.values({preventCancel});
  const first=it.next(), second=it.next(), stop=it.return!("stop"), last=it.next();
  if (!stream.locked || cancelled!==undefined) throw Error("returned ahead of reads");
  c.enqueue(4);
  c.enqueue(7);
  const values=[await first,await second,await stop,await last];
  if (values.map(r=>r.value).join()!=="4,7,stop," || values.map(r=>r.done).join()!=="false,false,true,true")
    throw Error("iteration order");
  if (stream.locked || cancelled!==(preventCancel ? undefined : "stop")) throw Error("iterator cleanup");
  if (preventCancel) {
    c.enqueue(9);
    const reader=stream.getReader();
    if ((await reader.read()).value!==9) throw Error("lost following read");
    reader.releaseLock();
  }
}
async function failOnce() {
  let c!:ReadableStreamDefaultController<number>;
  const s=new ReadableStream<number>({start(controller){c=controller;}});
  const it=s.values(), first=it.next().then(()=>false,e=>e==="stop");
  const second=it.next();
  c.error("stop");
  if (!await first || !(await second).done || s.locked) throw Error("iterator failed twice");
}
async function fromSource() {
  // lib.dom versions without from() own the global constructor. Exercise
  // the NSH overloads directly in the standalone SDK check.
  type Factory=typeof ReadableStream extends {from:unknown} ? typeof ReadableStream : typeof ReadableStream & {
    from<T>(items:AsyncIterable<T>):ReadableStream<T>;
    from<T>(items:Iterable<T>):ReadableStream<Awaited<T>>;
  };
  const streams=ReadableStream as Factory;
  const promise=Promise.resolve(42);
  const iter={
    [Symbol.asyncIterator](){return this;},
    async next(){return {value:promise,done:false as const};}
  };
  const s=streams.from(iter);
  iter.next=async ()=>{throw Error("changed next");};
  const reader=s.getReader();
  if ((await reader.read()).value!==promise) throw Error("unwrapped async value");
  await reader.cancel();
  const sync=streams.from([promise]);
  if ((await sync.getReader().read()).value!==42) throw Error("sync promise not awaited");
}
async function run() {
  await queuedReturn(false);
  await queuedReturn(true);
  await failOnce();
  await fromSource();
  status.set("iterator lifetimes passed");
}
run().catch(e=>{console.log(String(e));status.set(String(e));});
mount(()=><Text>{status()}</Text>);
