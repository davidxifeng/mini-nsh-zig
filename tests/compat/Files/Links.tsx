import fs from "fs/promises";
import { mount, signal, Text } from "nsh";
const state = signal("pending");
mount(() => <Text>{state()}</Text>);
async function check() {
  if (!(await fs.lstat("escape")).isSymbolicLink() || !(await fs.exists("escape")) ||
      !(await fs.readlink("escape")).endsWith("outside")) throw Error("links");
  const results = await Promise.allSettled([
    fs.readFile("escape/secret"), fs.writeFile("escape/secret", "bad"),
    fs.rename("source", "escape/new"), fs.readFile("file"), fs.writeFile("file", "bad"),
    fs.unlink("escape/secret"), fs.mkdir("escape/dir", {recursive:true}),
    fs.writeFile("hardlink", "bad"), fs.writeFile("../outside/secret", "bad"),
    fs.writeFile("nul\0.txt", "bad"), fs.writeFile("large", new Uint8Array(8*1024*1024+1)),
  ]);
  if (results.some(x => x.status !== "rejected")) throw Error("escaped grant");
  const last = results[results.length - 1];
  if (last.status !== "rejected" || last.reason.code !== "ERR_OUT_OF_RANGE") throw Error("quota");
  await fs.unlink("file");
  if (await fs.exists("file")) throw Error("unlink link");
  state.set("confined");
}
check();
