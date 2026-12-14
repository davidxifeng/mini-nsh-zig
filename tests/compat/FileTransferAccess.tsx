import {Input, Text, View, mount, signal} from "nsh";
import fs from "fs/promises";

const report = signal("idle");
let hovered = "";
const local = (uri: string) => decodeURIComponent(new URL(uri).pathname);
const denied = (p: Promise<unknown>) => p.then(() => false, e => e.code === "ERR_ACCESS_DENIED");

async function delivered(source: string, uris: string[]) {
  const path = local(uris[0]);
  const other = path.slice(0, path.lastIndexOf("/")) + "/other";
  uris.push("file://" + other);
  const checks = await Promise.all([
    fs.readFile(path, "utf8").then(text => text === "sample"),
    denied(fs.stat(other)),
    denied(fs.writeFile(path, "forbidden")),
  ]);
  report.set(checks.every(Boolean) ? source + " read only" : checks.join("/"));
}
mount(() => <View>
  <View testID="target" style={{height:40}}
    onFileDragEnter={e => { hovered = local(e.uris[0]); }}
    onFileDrop={e => delivered("drop", e.uris).catch(e => report.set(String(e)))}/>
  <Input testID="field" style={{height:40}} pasteBehavior="report"
    onPaste={e => delivered("paste", e.uris).catch(e => report.set(String(e)))}/>
  <View testID="check" onPress={async () => {
    report.set(await denied(fs.stat(hovered)) ? "no access" : "unexpected access");
  }}><Text>{report()}</Text></View>
</View>);
