import { runtimeVersion } from "nsh:rt";
import { Extensions } from "nsh/extensions";

// NSHB carries project code, not a signed update manifest. Until a launcher
// supplies a verifier there is no candidate, even with an explicit feed URL.
export function shellInfo() {
  return { nshVersion: runtimeVersion, packages: false };
}
export function runningPackage() { return null; }
export function installedExtensions() { return Extensions.list(); }
export async function checkForUpdate(options) { return null; }
export async function checkForPackage(options) { return null; }
export async function checkForExtension(id, options) {
  if (!id || id[0] === "." || /[\x00-\x1f\x7f-\x9f/\\:?#%]/.test(id))
    throw new TypeError(JSON.stringify(id) + " is no extension id");
  return null;
}
export async function promptForUpdate(options) {
  // No presenter without an updater host, even for an explicit check.
}

function unavailable(message = "no update this run can install: check 'canInstall' before installing") {
  throw Object.assign(new Error(message), { code: "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM" });
}
export async function downloadUpdate(onProgress, options) {
  if (options?.signal?.aborted)
    throw Object.assign(new Error("the download was aborted"), { name: "AbortError", code: "ABORT_ERR" });
  unavailable();
}
export async function installAndRestart() { unavailable(); }
export async function installOnQuit() { unavailable(); }
export async function downloadPackage(onProgress) {
  unavailable("no package to download: checkForPackage found none");
}
export async function restartToPackage() {
  throw new Error("nothing is downloaded: call downloadPackage first");
}
export async function downloadExtension(available, onProgress) {
  unavailable("no extension to download: checkForExtension found no build " +
    available.build + " of " + JSON.stringify(available.id));
}
