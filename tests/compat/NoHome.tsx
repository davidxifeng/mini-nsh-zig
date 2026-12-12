import os from "os";
import process from "process";
import { Text, mount } from "nsh";
let denied = false;
try { os.homedir(); } catch (e: any) {
  denied = e.code === "ERR_ACCESS_DENIED" && e.permission === "homeDir";
}
if (process.dataDir !== null || !denied) throw Error("directory isolation");
mount(() => <Text>isolated</Text>);
