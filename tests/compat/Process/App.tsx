import {Text, View, mount, signal} from "nsh";
import process, {spawn, run, type ExitResult, type ChildProcess} from "process";

const state = signal("waiting"), visible = signal(true), owner = signal("owned");
mount(() => <View>
  <Text>{state()}</Text>
  <Text>{owner()}</Text>
  <If when={visible()}>{() => {
    const child = spawn("/bin/sleep", ["30"]);
    child.on("exit", e => owner.set(e.signal === "SIGTERM" ? "cancelled" : "wrong signal"));
    return <Text>running</Text>;
  }}</If>
  <View testID="unmount" onPress={() => visible.set(false)}/>
</View>);

function check(ok: unknown, message: string) {
  if (!ok) throw Error(message);
}
function wait(child: ChildProcess) {
  return new Promise<ExitResult>(resolve => child.on("exit", resolve));
}
async function rejected(work: Promise<unknown>, code: string) {
  const error = await work.then(() => null, e => e);
  check(error?.code === code, "expected " + code + " got " + String(error));
  return error;
}
function thrown(fn: () => unknown, code: string) {
  try { fn(); } catch (e: any) {
    if (e.code === code || (code === "TypeError" && e instanceof TypeError)) return e;
    throw e;
  }
  throw Error("expected sync error " + code);
}

async function test() {
  check(process === globalThis.process && spawn === process.spawn, "module identity");
  const denial = thrown(() => spawn("/usr/bin/printf"), "ERR_ACCESS_DENIED");
  check(denial.permission === "process" && denial.resource === "/usr/bin/printf", "exact path");
  await rejected(run("/usr/bin/true"), "ERR_ACCESS_DENIED"); // manifest only, no test host grant
  await rejected(run("/bin/echo"), "ERR_ACCESS_DENIED"); // test host only
  const missing = await rejected(run("/nonexistent/nsh-fixture"), "ENOENT");
  check(missing.path === "/nonexistent/nsh-fixture" && missing.syscall === "spawn " + missing.path, "launch error");
  const data = process.dataDir!;
  const bad = await rejected(run("/bin/pwd", [], {cwd:data}), "ERR_ACCESS_DENIED");
  check(bad.permission === "fs" && bad.resource === data, "cwd requires write grant");
  await rejected(run("/bin/pwd", [], {cwd:data + "/allowed/../other"}), "ERR_ACCESS_DENIED");
  await rejected(run("/bin/pwd", [], {cwd:data + "/allowed/link"}), "ERR_ACCESS_DENIED");
  check((await run("/bin/pwd")).stdout.trim() === data, "default cwd");
  check((await run("/bin/pwd", [], {cwd:data + "/allowed"})).stdout.trim() === data + "/allowed", "explicit cwd");
  const env = (await run("/usr/bin/env")).stdout.split("\n");
  check(env.includes("MINI_NSH_TEST_ENV=allowed") && !env.some(x=>x.startsWith("MINI_NSH_HIDDEN=")), "child env");
  thrown(() => spawn("printf", ["x\0y"]), "TypeError");
  check(await run("printf", [], {timeoutMs:-1}).then(()=>false, e=>e instanceof TypeError), "reject bad timeout");
  const arg = "literal * | $(printf text) さくら";
  const result = await run("printf", ["%s", arg]);
  check(result.stdout === arg && !result.stderr && result.code === 0 && result.signal === null, "literal args");
  check((await run("/usr/bin/false")).code === 1, "ordinary nonzero exit");
  const child = spawn("/bin/cat", [], {stdin:"pipe", lines:true});
  check(child.pid > 0 && child instanceof process.ChildProcess, "pid");
  const output: string[] = [];
  check(child.on("stdout", text => {
    output.push(text);
    if (text === "一") { child.write("\n二\nlast"); child.end(); child.end(); }
  }) === child, "on chains");
  thrown(() => child.write("x".repeat(1048577)), "ERR_NSH_QUOTA_EXCEEDED");
  child.write("一\r\n");
  const code = await wait(child);
  check(code.code === 0 && output.join("|") === "一||二|last", "line ordering " + output);
  let late = false;
  child.on("exit", e => { late = e.code === 0; });
  check(late, "late listener");
  thrown(() => child.write(""), "TypeError");
  const released = spawn("/usr/bin/false");
  const completion = wait(released);
  check(released[Symbol.dispose] === released.dispose, "process alias");
  released[Symbol.dispose]();
  released.dispose();
  thrown(() => released.pid, "TypeError");
  check((await completion).code === 1, "exit listener survived release");
  const timer = spawn("/bin/sleep", ["30"], {timeoutMs:40});
  thrown(() => timer.write(""), "TypeError");
  for (let i=0;i<64;i++) timer.on("stdout", () => {});
  thrown(() => timer.on("stdout", () => {}), "ERR_NSH_QUOTA_EXCEEDED");
  const timed = await wait(timer);
  check(timed.signal === "SIGTERM" && timed.errorCode === "ETIMEDOUT", "spawn deadline " + JSON.stringify(timed));
  await rejected(run("/bin/sleep", ["30"], {timeoutMs:40}), "ETIMEDOUT");
  const flood = ["/usr/bin/head", "-c", "8388609", "/dev/zero"];
  await rejected(run(flood[0], flood.slice(1)), "ERR_CHILD_PROCESS_STDIO_MAXBUFFER");
  const limited = spawn(flood[0], flood.slice(1), {lines:true});
  const resultLine = wait(limited);
  limited.dispose();
  const line = await resultLine;
  check(line.errorCode === "ERR_CHILD_PROCESS_STDIO_MAXBUFFER", "line limit");
  const echo = spawn("nsh-test-echo", [], {stdin:"pipe"});
  let text = "", diagnostic = "";
  echo.on("stdout", part => {
    text += part;
    if (text === "ready") echo.write("reply\n");
  }).on("stderr", part => { diagnostic += part; });
  const finished = await wait(echo);
  check(text === "ready€reply\n" && diagnostic === "warning" && finished.code === 17, "split UTF-8 and stderr");
  const busy: ChildProcess[] = [];
  for (let i=0;i<32;i++) busy.push(spawn("/bin/sleep", ["30"]));
  thrown(() => spawn("printf"), "ERR_NSH_QUOTA_EXCEEDED");
  await rejected(run("printf"), "ERR_NSH_QUOTA_EXCEEDED");
  for (const item of busy) item.kill();
  const statuses = await Promise.all(busy.map(wait));
  check(statuses.every(e=>e.signal === "SIGTERM"), "killed children");
}
test().then(() => state.set("process passed"), e => { console.log(String(e), e.stack); state.set("failed"); });
