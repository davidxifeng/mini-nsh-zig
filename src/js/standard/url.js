import { urlConvert } from "nsh:rt";

// Keep the original WHATWG constructors and their brands across global replacement.
export const { URL, URLSearchParams } = globalThis;
export function domainToASCII(name) { return urlConvert(0, name); }
export function domainToUnicode(name) { return urlConvert(1, name); }
export function pathToFileURL(path) { return new URL(urlConvert(2, path)); }

// LLRT on macOS preserves escapes, even when passed a URL object.
export function fileURLToPath(url) { return String(url).replace(/^(?:file:\/\/)+/, ""); }

export function format(input, options) {
  const u = new URL(String(input));
  let value = u.protocol + "//";
  if (options?.auth !== false && u.username)
    value += u.username + (u.password ? ":" + u.password : "") + "@";
  value += (options?.unicode === true ? domainToUnicode(u.host) : u.host) + u.pathname;
  if (options?.search !== false) value += u.search;
  if (options?.fragment !== false) value += u.hash;
  return value;
}

export function urlToHttpOptions(input) {
  const u = new URL(String(input));
  const out = {protocol:u.protocol, hostname:u.hostname};
  if (u.hash) out.hash = u.hash.slice(1);
  if (u.search) out.search = u.search;
  out.pathname = u.pathname;
  out.path = u.pathname + u.search;
  out.href = u.href;
  if (u.username) out.auth = u.username + ":" + u.password;
  if (u.port) out.port = u.port;
  return out;
}
export default {URL, URLSearchParams, domainToASCII, domainToUnicode, pathToFileURL,
                fileURLToPath, format, urlToHttpOptions};
