import { mount, signal, Text, View, type PasteEvent } from "nsh";
import { Input } from "nsh/base";

const value = signal("草稿"), log = signal(""), detail = signal(""), read = signal("");
const limit = signal(4), report = signal(false);
let saved: File | undefined;
function pasted(e: PasteEvent) {
  log.set(log()+"P");
  saved = e.files[0];
  const big = e.tooLarge[0];
  detail.set([e.text,e.html,e.uris.join(","),e.files.length,saved?.name,saved?.type,
    saved?.size,e.tooLarge.length,big?.name,big?.type,big?.size].join("|"));
}
mount(() => <View>
  <Input testID="paste" style={{height:40}} value={value()} onPaste={pasted}
    pasteBehavior={report() ? "report" : "insert"} pasteMaxSize={limit()}
    onChange={e => { log.set(log()+"C"); value.set(e.value); }}/>
  <Text>Log {log()}</Text><Text>{detail()}</Text><Text>{read()}</Text>
  <View testID="report" onPress={() => { report.set(true); limit.set(0); }}/>
  <View testID="read" onPress={async () => {
    if (!(saved instanceof File)) throw Error("expected File");
    const bytes = await saved.bytes();
    bytes[0] = 42;
    read.set((await saved.bytes()).join(",")+"/"+(await saved.slice(1,3).bytes()).join(","));
  }}/>
</View>);
