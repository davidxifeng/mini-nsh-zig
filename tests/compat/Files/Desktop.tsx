import process from "process";
import { mount, signal, Text } from "nsh";
import { openPath, revealPath, moveToTrash } from "nsh/desktop";

const status = signal("waiting");
mount(() => <Text>{status()}</Text>);
const root = process.dataDir!;
const notes = root + "/notes";
const denied = "ERR_ACCESS_DENIED";
const offline = "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM";

async function expect(op: (path: string) => Promise<unknown>, path: string, code: string) {
  const result = op(path);
  const error = await result.then(() => null, e => e);
  if (code === "type" && error instanceof TypeError) return;
  if (error?.code !== code || error?.path !== path) throw Error("expected " + code + " for " + path + " got " + error);
  if (code === denied && (error.permission !== "fs" || error.resource !== path)) throw Error("missing grant context");
}

async function run() {
  for (const op of [openPath, revealPath, moveToTrash]) {
    await expect(op, "relative", "type");
    await expect(op, notes + "/nul\0", "type");
    await expect(op, root + "/outside/secret", denied);
    await expect(op, notes + "/escape/secret", denied);
    await expect(op, notes + "/missing", "ENOENT");
    await expect(op, notes + "/source", offline);
  }
  await Promise.all([
    expect(openPath, notes + "/alias", offline),
    expect(revealPath, notes + "/external", denied),
    expect(openPath, notes + "/external", denied),
    expect(openPath, notes + "/dangling", "ENOENT"),
    expect(openPath, root + "/out/export", denied),
    expect(moveToTrash, notes + "/escape/nonexistent", denied),
    expect(moveToTrash, root + "/public/read-only", denied),
    expect(moveToTrash, notes, denied),
    expect(moveToTrash, notes + "/external", offline),
    expect(moveToTrash, notes + "/dangling", offline),
  ]);
  status.set("desktop paths passed");
}
run();
