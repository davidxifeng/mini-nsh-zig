import { mount, signal, Text, View, type FileDragEvent, type FileDropEvent } from "nsh";

const log = signal(""), summary = signal("ready"), result = signal(""), show = signal(true);
let files: FileDropEvent["files"] = [];
const describe = (e:FileDragEvent) => [e.uris.join(","),e.mimeTypes.join(","),e.links.join(",")].join("|");
function drop(e:FileDropEvent) {
  log.set(log() + "D");
  files = e.files;
  summary.set([describe(e), e.pagePosition?.x, e.pagePosition?.y, files.map(f => f.name).join(",")].join("|"));
}
async function read() {
  const values = [];
  for (const f of files) {
    if (f.status === "tooLarge" && f.file === null) {
      values.push("large " + f.size);
      continue;
    }
    const file = f.file;
    if (!(file instanceof File) || f.type !== file.type || f.name !== file.name || f.size !== file.size)
      throw Error("inconsistent dropped file");
    const first = await file.slice(0, 2).bytes();
    first.fill(0);
    values.push(f.size + ":" + (await file.slice(0, 2).bytes()).join(","));
  }
  result.set(values.join("/"));
}
mount(() => <View>
  <If when={show()}>
    <View testID="target" style={{height:80,width:200}} onFileDrop={drop}
      onFileDragEnter={e => { log.set(log()+"E"); summary.set(describe(e)); }}
      onFileDragLeave={() => log.set(log()+"L")}/>
  </If>
  <View testID="toggle" onPress={() => show.set(!show())}><Text>Toggle</Text></View>
  <View testID="read" onPress={read}><Text>Read</Text></View>
  <Text>Events {log()}</Text><Text>{summary()}</Text><Text>{result()}</Text>
</View>);
