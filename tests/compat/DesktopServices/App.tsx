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
  check(!await Clipboard.hasImage() && await Clipboard.readImage() === null, "no image");
  // 2x1 monochrome TIFF. AppKit accepts TIFF, NSH exposes a PNG on read.
  const tiff = "data:image/tiff;base64,SUkqAAgAAAAKAAABBAABAAAAAgAAAAEBBAABAAAAAQAAAAIBAwABAAAACAAAAAMBAwABAAAAAQAAAAYBAwABAAAAAQAAABEBBAABAAAAhgAAABUBAwABAAAAAQAAABYBBAABAAAAAQAAABcBBAABAAAAAgAAABwBAwABAAAAAQAAAAAAAAAA/w==";
  await Clipboard.writeImage(tiff);
  check(await Clipboard.hasImage() && !await Clipboard.hasText(), "image replaces text");
  const reading = Clipboard.readImage();
  await Clipboard.writeText("after");
  const png = await reading;
  if (!png || !png.url.startsWith("data:image/png;base64,iVBORw0KGgo") ||
      png.size.width !== 2 || png.size.height !== 1) throw Error("TIFF snapshot");
  check(await Clipboard.readText() === "after", "concurrent write");
  await Clipboard.writeImage(png.url);
  check((await Clipboard.readImage())?.url === png.url, "original PNG bytes");
  const reads = Array.from({length:4}, () => Clipboard.readImage());
  let limited = false;
  try { await Clipboard.readImage(); } catch (e: any) { limited = e.code === "ERR_NSH_QUOTA_EXCEEDED"; }
  check(limited && (await Promise.all(reads)).every(img => img?.url === png.url), "bounded image snapshots");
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
