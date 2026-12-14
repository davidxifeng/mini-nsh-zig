import { connect, Socket } from "net";
import net from "net";
import { host, mount, signal, Text } from "nsh";

const port = Number(host.params.port);
const endpoint = {host:"127.0.0.1", port};
const status = signal("connecting");
mount(() => <Text>{status()}</Text>);
function check(condition: unknown, detail: string) {
  if (!condition) throw Error(detail);
}
const code = (promise: Promise<unknown>) => promise.then(() => "allowed", e => e.code);

async function run() {
  check(net.connect === connect, "default export");
  check(await code(connect({host:"localhost", port})) === "ERR_ACCESS_DENIED", "exact host");
  if (!host.params.online) {
    check(await code(connect(endpoint)) === "ERR_ACCESS_DENIED", "refused");
    status.set("denied");
    return;
  }
  const socket = await connect(endpoint);
  check(socket instanceof Socket, "socket");
  check(await code(socket.read(1048577)) === "ERR_OUT_OF_RANGE", "read limit");
  check(await code(socket.write("桜".repeat(350000))) === "ERR_OUT_OF_RANGE", "write limit");
  const first = socket.read(1);
  const second = socket.read(1);
  await Promise.all([socket.write("桜"), socket.write("!"), socket.write("\n")]);
  check((await first)?.[0] === 65 && (await second)?.[0] === 66, "ordered reads");
  check(await socket.read() === null, "EOF");
  socket.close();
  socket.close();
  check(await code(socket.write("x")) === "ERR_SOCKET_CLOSED", "late write");
  check(socket.dispose === socket[Symbol.dispose], "disposal alias");
  socket.dispose();
  socket[Symbol.dispose]();
  let stale = false;
  try { socket.close(); } catch (e) { stale = e instanceof TypeError; }
  check(stale, "stale socket");
  const other = await connect(endpoint);
  const interrupted = other.read();
  other.close();
  check(await interrupted === null && await other.read() === null, "interrupted read");
  const draining = await connect(endpoint);
  const sent = draining.write("queued\n");
  const reply = draining.read(1);
  draining.dispose();
  await sent;
  check((await reply)?.[0] === 65, "pending read outlives handle");
  // Leave a connected socket alive at VM destruction.
  const last = await connect(endpoint);
  await last.write("dispose\n");
  (globalThis as any).pendingSocket = last;
  status.set("tcp passed");
}
run().catch(e => status.set(String(e)));
