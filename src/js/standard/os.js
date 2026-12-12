import { systemInfo } from "nsh:rt";
export const EOL = "\n";
export function platform() { return systemInfo(0); }
export function arch() { return systemInfo(1); }
export function homedir() {
  const path = systemInfo(3);
  if (path) return path;
  const error = new Error("os.homedir() unavailable");
  if (path === "") {
    error.code = "ERR_ACCESS_DENIED";
    error.permission = "homeDir";
    error.resource = "";
  } else error.code = "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM";
  throw error;
}
export default {EOL, platform, arch, homedir};
