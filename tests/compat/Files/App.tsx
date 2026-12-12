import fs, { readFile, writeFile, stat } from "fs/promises";
import process from "process";
import path from "path";
import { mount, signal, Text } from "nsh";
function check(condition: unknown, what: string) {
  if (!condition) throw new Error(what);
}
async function denied(work: Promise<unknown>) {
  const reason = await work.then(() => null, e => e);
  check(reason?.code === "ERR_ACCESS_DENIED" && reason.permission === "fs", "expected denial");
}
const state = signal("loading");
mount(() => <Text>{state()}</Text>);
async function run() {
  const root = process.dataDir!;
  const notes = path.join(root, "notes");
  const dir = path.join(notes, "日記");
  const tmp = path.join(dir, "draft.tmp");
  const file = path.join(dir, "one.md");
  const bytes = path.join(dir, "two.png");
  await denied(fs.writeFile(root + "/notes2/bad", "no"));
  await denied(fs.writeFile(notes + "/../public/private", "no"));
  await denied(fs.readFile(root + "/out/file"));
  await fs.mkdir(dir, {recursive:true, mode:0o700});
  await fs.mkdir(dir, {recursive:true});
  const missing = await readFile(file).catch(e => e);
  check(missing.code === "ENOENT" && missing.path === file && missing.syscall === "readFile", "missing");
  const text = "桜\0🌸";
  await writeFile(tmp, text);
  await denied(fs.rename(tmp, root + "/public/private"));
  await fs.rename(tmp, file);
  const input = new Uint8Array([1, 0, 200, 255, 4]);
  const pending = writeFile(bytes, input.subarray(1,4));
  input.fill(0);
  await pending;
  const [content, binary, meta, dirs] = await Promise.all([
    readFile(file, "utf-8"), readFile(bytes), stat(file), fs.readdir(notes, {withFileTypes:true}),
  ]);
  check(content === text && binary instanceof Uint8Array && binary.join(",") === "0,200,255", "contents");
  check(meta.isFile() && meta.size === 8 && meta.mtime instanceof Date && meta.mtimeMs > 0, "stat");
  check(dirs.some(d => d.name === "日記" && d.isDirectory()), "directory");
  check((await fs.readdir(dir)).join(",") === "one.md,two.png", "sorted entries");
  check(!(await fs.exists(tmp)) && await fs.exists(file), "exists");
  check(await readFile("日記/one.md", {encoding:"utf8"}) === text, "relative read");
  check(await readFile("${dataDir}/notes/日記/one.md", "utf8") === text, "root alias");
  await Promise.all([fs.unlink(bytes), fs.unlink(file)]);
  await fs.rmdir(dir);
  check(!(await fs.exists(dir)), "rmdir");
  state.set("done");
}
run();
