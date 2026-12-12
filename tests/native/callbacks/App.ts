import { createText, insert } from "nsh";
import { Calls, Counter } from "callback-probe";

function check(value: unknown, label: string) {
  if (!value) throw Error(label);
}

function cycle() {
  const owner: Counter = new Counter(() => String(owner.read));
  check(typeof owner.read() === "string", "retained callback");
}

async function run() {
  const events: string[] = [];
  Calls.post(word => events.push(word));
  check(events.length === 0, "reentrant post");
  check(Calls.immediate((name, n) => name + n) === "桜42", "typed arguments");
  let caught = "";
  try {
    Calls.immediate(() => { throw Error("sync failure"); });
  } catch (error) {
    caught = String(error);
  }
  check(caught.includes("sync failure"), "throw to Rust and back");
  const persistent = new Counter(() => "alive");
  for (let i = 0; i < 6000; i++) cycle();
  check(Calls.dropped() > 0, "unreachable cycles");
  check(persistent.read() === "alive", "live callback survived GC");
  persistent.dispose();
  check(await Calls.answer(n => String(n)) === "23", "plain result");
  check(events.join(" ") === "first second", "post order");
  // NSH's Callback<A, String> declarations name the settled type. Exercise
  // the additional promise path taken by call_async at the VM boundary.
  const asyncReply = async (n: number) => "reply " + await Promise.resolve(n);
  check(await Calls.answer(asyncReply as unknown as (n: number) => string) === "reply 23", "async return");
  const reject = async () => { throw Object.assign(Error("rejected"), { code: 42 }); };
  const detail = await Calls.detail(reject as unknown as () => string);
  check(detail.startsWith("rejected:true:") && detail.includes('"code":42') &&
      detail.includes('"message":"rejected"'), "rejection details " + detail);
  check(await Calls.answer(n => String(n)) === "23", "recovered");
  insert(1, createText("callbacks passed"));
}
run();
