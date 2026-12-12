const process = globalThis.process;
export const { platform, arch, dataDir, cacheDir, logFile, env, nextTick, exit } = process;
export default process;
