import { Input, Text, View, mount, signal, type FileDropEvent } from "nsh";

const events = signal("");
const summary = signal("");
const active = signal(true);
function log(name: string) { events.set(events() + name); }
function drop(event: FileDropEvent) {
  log("D");
  summary.set([event.uris.join(","),event.mimeTypes.join(","),event.links.join(","),
    event.files.length,event.pagePosition?.x,event.pagePosition?.y].join("|"));
}
mount(() => <View>
  <View testID="outer" style={{height:120,width:200}}
    onFileDragEnter={() => log("A")} onFileDragLeave={() => log("a")} onFileDrop={drop}>
    <View style={{height:60,width:100}} {...{get onFileDrop() { return active() ? drop : undefined; }}}
      onFileDragEnter={e => log("B"+e.uris.length+e.links.length)} onFileDragLeave={() => log("b")}>
      <Input testID="field" style={{height:40,width:80}} value="unchanged"/>
    </View>
    <View testID="line" style={{height:40,width:100}}/>
  </View>
  <View testID="toggle" style={{height:20}} onPress={() => active.set(false)}/>
  <Text>Events {events()}</Text><Text>{summary()}</Text>
</View>);
