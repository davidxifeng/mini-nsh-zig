// Operations and flags match files.zig. Keep the happy path to one promise
// for reads and writes. Only metadata requests construct wrapper objects.
import { fileOp } from "nsh:rt";
function run(op, path, value, flags = 0) {
  try { return fileOp(op, path, value, flags); }
  catch (e) { return Promise.reject(e); }
}
export function readFile(path, encoding) {
  if (encoding == null) return run(0, path);
  if (typeof encoding === "object") encoding = encoding.encoding;
  if (typeof encoding !== "string" || !/^utf-?8$/i.test(encoding)) return Promise.reject(new TypeError("expected UTF-8"));
  return run(0, path, undefined, 1);
}
export function writeFile(path, data) { return run(1, path, data); }
export function mkdir(path, options) {
  const mode = options?.mode ?? 0o777;
  if (!Number.isInteger(mode) || mode < 0 || mode > 0o777) return Promise.reject(new RangeError("invalid mode"));
  return run(2, path, undefined, mode | (options?.recursive ? 0o1000 : 0));
}
export function exists(path) { return run(3, path); }
export function unlink(path) { return run(4, path); }
export function rmdir(path) { return run(5, path); }
export function rename(from, to) { return run(6, from, to); }
export class Stats {
  constructor([size, mode, mtimeMs, atimeMs, birthtimeMs]) {
    Object.assign(this, {size, mode, mtimeMs, atimeMs, birthtimeMs});
  }
  get mtime() { return new Date(this.mtimeMs); }
  get atime() { return new Date(this.atimeMs); }
  get birthtime() { return new Date(this.birthtimeMs); }
  isFile() { return (this.mode & 0o170000) === 0o100000; }
  isDirectory() { return (this.mode & 0o170000) === 0o040000; }
  isSymbolicLink() { return (this.mode & 0o170000) === 0o120000; }
}
export async function stat(path) { return new Stats(await run(7, path)); }
export async function lstat(path) { return new Stats(await run(8, path)); }
export function readlink(path) { return run(9, path); }
export class Dirent {
  constructor(name, directory) { this.name = name; this.directory = directory; }
  isDirectory() { return this.directory; }
}
export async function readdir(path, options) {
  const typed = !!options?.withFileTypes;
  const entries = await run(10, path, undefined, +typed);
  if (!typed) return entries;
  const list = [];
  for (let i = 0; i < entries.length; i += 2) list.push(new Dirent(entries[i], entries[i+1]));
  return list;
}
export default {readFile, writeFile, mkdir, exists, unlink, rmdir, rename, stat, lstat, readlink, readdir, Stats, Dirent};
