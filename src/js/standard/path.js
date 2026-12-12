// POSIX paths. Keep purely lexical operations in the VM.
import { systemInfo } from "nsh:rt";

export const sep = "/", delimiter = ":";
const cwd = systemInfo(4);
function string(part) {
  if (typeof part !== "string") throw new TypeError("expected a path string");
  return part;
}
export function isAbsolute(path) { return string(path).startsWith("/"); }
export function normalize(path) {
  const abs = isAbsolute(path), result = [];
  for (const word of path.split("/")) {
    if (!word || word === ".") continue;
    if (word !== "..") result.push(word);
    else if (result.length && result[result.length - 1] !== "..") result.pop();
    else if (!abs) result.push(word);
  }
  if (!result.length && abs) return "/";
  return (abs ? "/" : "") + (result.join("/") || ".") + (path.endsWith("/") ? "/" : "");
}
export function join(...parts) {
  return normalize(parts.map(string).filter(Boolean).join("/"));
}
export function resolve(...parts) {
  let start = parts.length;
  while (start && !isAbsolute(parts[--start])) {}
  const absolute = parts.length && isAbsolute(parts[start]);
  const path = join(absolute ? "" : cwd, ...parts.slice(start));
  return path.length > 1 && path.endsWith("/") ? path.slice(0, -1) : path;
}
export function relative(from, to) {
  const a = resolve(from).split("/").filter(Boolean), b = resolve(to).split("/").filter(Boolean);
  let i = 0;
  while (i < a.length && a[i] === b[i]) i++;
  return Array(a.length - i).fill("..").concat(b.slice(i)).join("/");
}
function end(path) {
  let n = string(path).length;
  while (n && path[n-1] === "/") n--;
  return n;
}
export function basename(path, suffix = "") {
  const n = end(path);
  const leaf = path.slice(path.lastIndexOf("/", n-1) + 1, n);
  return string(suffix) && leaf.endsWith(suffix) ? leaf.slice(0, -suffix.length) : leaf;
}
export function dirname(path) {
  const i = path.lastIndexOf("/", end(path)-1);
  if (i <= 0) return isAbsolute(path) ? "/" : ".";
  return i === 1 && path[0] === "/" ? "//" : path.slice(0,i);
}
export function extname(path) {
  const leaf = basename(path), i = leaf.lastIndexOf(".");
  return i <= 0 || leaf === ".." ? "" : leaf.slice(i);
}
export function parse(path) {
  const root = isAbsolute(path) ? "/" : "";
  const base = basename(path), ext = extname(base);
  const dir = path.includes("/", 0) && path.lastIndexOf("/", end(path)-1) >= 0 ? dirname(path) : root;
  return {root, dir, base, ext, name: base.slice(0, base.length - ext.length)};
}
export function format(parts) {
  const dir = parts.dir || parts.root || "";
  const ext = parts.ext || "";
  const leaf = parts.base || (parts.name || "") + (ext && ext[0] !== "." ? "." : "") + ext;
  return dir && dir !== parts.root ? dir + "/" + leaf : dir + leaf;
}
export default {sep, delimiter, isAbsolute, normalize, join, resolve, relative, basename, dirname, extname, parse, format};
