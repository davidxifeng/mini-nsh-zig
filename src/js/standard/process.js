import { systemInfo } from "nsh:rt";
export const platform = systemInfo(0), arch = systemInfo(1);
export const dataDir = systemInfo(2);
export const cacheDir = systemInfo(5);
export default {platform, arch, dataDir, cacheDir};
