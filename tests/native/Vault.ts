import { createText, insert, nativeModule } from "nsh";
import { StoatMeta, Vault } from "stoatmd/native";
import { root } from "./fixture";

function check(value: unknown, label: string) {
  if (!value) throw Error(label);
}
function throws(fn: () => unknown) {
  try { fn(); } catch (e) { return e instanceof Error; }
  return false;
}
const mod = nativeModule<typeof import("stoatmd/native")>("stoatmd/native");
check(mod === nativeModule("stoatmd/native") && mod.Vault === Vault, "module identity");
check(throws(() => nativeModule("unregistered")), "unknown module");
check(throws(() => Vault.open(null as any)), "argument validation");
const v = Vault.open(root);
check(v instanceof Vault && v.root === root, "class identity");
const note = "日記.md";
const content = "안녕 🌸\0Zig";
const created = v.create(note, content);
check(created.ok && !created.conflict && created.mtimeMs > 0, "create");
check(v.write(note, "stale", 1).conflict && v.read(note).content === content, "conflict");
check(v.write(note, "edited", created.mtimeMs).ok, "update");
check(v.listRecursive("").some(row => row.path === note), "list");
v.createBytes("preview.png", new Uint8Array([9, 0, 128, 255, 9]).subarray(1, 4));
const bytes = v.readBytes("preview.png");
check(bytes instanceof Uint8Array && bytes.join(",") === "0,128,255", "bytes");
check(throws(() => v.read("missing.md")), "missing file");
check(v[Symbol.dispose] === v.dispose, "symbol");
v[Symbol.dispose]();
check(throws(() => v.read(note)), "disposed");
insert(1, createText(StoatMeta.productName()));
