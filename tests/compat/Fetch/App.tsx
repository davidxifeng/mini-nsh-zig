import { mount, signal, Text } from "nsh";
import path from "./settings.json?url";

const status = signal("loading");
mount(() => <Text>{status()}</Text>);
function check(ok: boolean, label: string) {
  if (!ok) throw Error(label);
}
async function rejects(p: Promise<unknown>) {
  check(await p.then(() => false, e => e instanceof TypeError), "expected rejection");
}
async function run() {
  const response = await fetch(path.replace("asset:", "ASSET:") + "?v=3#tag");
  check(response.ok && response.status === 200 && response.url === path + "?v=3", "response URL");
  check(response.headers.get("Content-Type") === "application/json", "type");
  check(response instanceof Response && response.headers instanceof Headers, "shared response API");
  const stream = response.clone().body!.getReader();
  check(!(await stream.read()).done && (await stream.read()).done, "asset stream");
  stream.releaseLock();
  const copy = response.clone();
  const bytes = await response.bytes();
  bytes.fill(0);
  check(response.bodyUsed && !copy.bodyUsed, "clone");
  await rejects(response.text());
  check((await copy.json()).name === "花", "independent bytes");
  const head = await fetch(path, {method: "HEAD"});
  check(head.headers.get("Content-Length") === String(bytes.length) && await head.text() === "", "head");
  const blob = await (await fetch(path)).blob();
  check(blob.type === "application/json" && await blob.slice(2, 6).text() === "name", "blob slice");
  for (const url of ["asset:/unknown", "nsh:desktop", "file:///private", "https://invalid.invalid",
    "asset:/../settings.json", "asset:/%2E./settings.json", "asset://settings.json", "asset:/a%2fb"]) {
    await rejects(fetch(url));
  }
  await rejects(fetch(path, {method: "POST"}));
  status.set("asset fetch passed");
}
run();
