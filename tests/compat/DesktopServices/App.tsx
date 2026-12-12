import { Clipboard, openUrl, mount, Text, signal } from "nsh";
import { Clipboard as clipboard } from "nsh/clipboard";
import { openUrl as open } from "nsh/device";

const status = signal("waiting");
function check(ok: unknown, name: string) {
  if (!ok) throw Error(name);
}
async function verify() {
  check(clipboard === Clipboard && open === openUrl, "submodule identity");
  check(!await Clipboard.hasText() && await Clipboard.readText() === "", "private state");
  const text = "さくら🌸\0Zig";
  const saved = Clipboard.write({ text, html: "<strong>test</strong>" });
  const first = Clipboard.readText();
  const second = Clipboard.writeText("changed");
  check(await saved === "written" && await first === text && await second === "written", "write order");
  check(await Clipboard.hasText() && await Clipboard.readText() === "changed", "read");
  check((await Clipboard.readFiles()).length === 0, "files");
  for (const link of ["file:///tmp", "missing", "javascript:bad", "http://example.com/a b"]) {
    let refused = false;
    try { await openUrl(link); } catch (e) { refused = e instanceof TypeError; }
    check(refused, "malformed link");
  }
  const url = "http://example.invalid";
  let denied = false;
  try { await openUrl(url); } catch (e: any) {
    denied = e.code === "ERR_ACCESS_DENIED" && e.permission === "openUrl" && e.resource === url;
  }
  check(denied, "scheme");
  check(!(await open("https://example.invalid/path")).opened, "never launch in tests");
  check(!(await open("mailto:test@example.invalid")).opened, "never launch mail");
  status.set("services passed");
}
mount(() => <Text>{status()}</Text>);
verify();
