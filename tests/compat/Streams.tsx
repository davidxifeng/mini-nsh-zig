
import { mount, signal, Text } from "nsh";
const status = signal("pending");
function check(value: boolean, label: string) { if (!value) throw Error(label); }
async function run() {
  const chunks: string[] = [];
  const source = new Blob(["🍒", "abc"]).stream();
  await source.pipeThrough(new TextDecoderStream()).pipeThrough(new TransformStream<string,string>({
    transform(text, ctl) { ctl.enqueue(text.toUpperCase()); },
    flush(ctl) { ctl.enqueue("!"); },
  })).pipeTo(new WritableStream<string>({write(s) { chunks.push(s); }}, new CountQueuingStrategy({highWaterMark:1})));
  check(chunks.join("") === "🍒ABC!" && !source.locked, "blob pipeline");
  const data = new Uint8Array([10,1,2,3,4,11]);
  const bytes = new ReadableStream({type:"bytes",start(c) { c.enqueue(data.subarray(1,5)); c.close(); }});
  const reader = bytes.getReader({mode:"byob"});
  const view = new Uint8Array(8).subarray(2,6);
  const r = await reader.read(view,{min:4});
  check(data.byteLength === 0 && view.byteLength === 0 && r.value?.join() === "1,2,3,4" && r.value.byteOffset === 2, "transfer bounds");
  await reader.closed;
  reader.releaseLock();
  const sink = new WritableStream<string>({write() { throw Error("stop"); }});
  let reason = "";
  const forever = new ReadableStream<string>({pull(c) { c.enqueue("x"); },cancel(e) { reason = e.message; }});
  await forever.pipeTo(sink).catch(() => {});
  check(reason === "stop" && !sink.locked && !forever.locked, "sink failure cancels source");
  status.set("streams passed");
}
run().catch(e => status.set(String(e)));
mount(() => <Text>{status()}</Text>);
