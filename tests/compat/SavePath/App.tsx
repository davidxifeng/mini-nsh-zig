import { mount, signal, Text } from "nsh";
import { pickSavePath } from "nsh/desktop";
import { writeFile } from "fs/promises";

const status = signal("waiting");
mount(() => <Text>{status()}</Text>);

async function invalid(value: any, kind: typeof Error) {
  const work = pickSavePath(value);
  const reason = await work.then(() => null, error => error);
  if (!(reason instanceof kind)) throw Error("invalid save options accepted");
}

async function run() {
  await invalid({directory: "relative"}, TypeError);
  await invalid({fileName: 5}, TypeError);
  await invalid({extra: true}, TypeError);
  await invalid({filters: [{extensions: ["md"]}]}, TypeError);
  await invalid({filters: [{name: "md", extensions: ["md"], extra: 1}]}, TypeError);
  await invalid({filters: [{name: "empty", extensions: ["*.", " "]}]}, RangeError);
  const path: string | null = await pickSavePath({
    directory: "/", fileName: "保存.md", title: "Export", buttonLabel: "Save",
    filters: [{name: "Markdown", extensions: [" *.MD ", ".md"]}, {name: "Text", extensions: ["md", "txt"]}],
  });
  if (path === null) return "save cancelled";
  if (!path.startsWith("/") || !path.endsWith("/保存.md")) throw Error("bad save path");
  const error = await writeFile(path, "no grant").then(() => null, reason => reason);
  if (error?.code !== "ERR_ACCESS_DENIED") throw Error("picker granted write");
  return "save passed";
}
run().then(result => status.set(result));
