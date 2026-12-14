import {mount, signal, Text, View} from "nsh";
import {RichEditor, type RichEditorPastedFiles} from "nsh/base";
import fs from "fs/promises";

const enabled=signal(false), result=signal("waiting");
async function denied(p:Promise<unknown>) {
  return p.then(()=>false,e=>e.code==="ERR_ACCESS_DENIED");
}
async function receive({paste}:{paste:RichEditorPastedFiles}) {
  const root=paste.text, selected=root+"/selected file";
  if (paste.uris.length===4) {
    const paths=await Promise.all([
      fs.readFile(root+"/alias","utf8").then(s=>s==="sample"),
      fs.readFile(selected,"utf8").then(s=>s==="sample"),
      fs.readdir(root+"/folder").then(entries=>entries.join()==="child"),
      denied(fs.stat(root+"/folder/child")),
      denied(fs.stat(root+"/escape")),
      denied(fs.stat(root+"/../outside.txt")),
      denied(fs.stat(root+"/missing")),
    ]);
    result.set(paths.every(Boolean) ? "scoped paths" : paths.join("/"));
    return;
  }
  const fake="file://"+root+"/other";
  paste.uris.push(fake);
  const checks=await Promise.all([
    fs.stat(selected).then(s=>s.isFile()),
    fs.readFile(selected,"utf8").then(s=>s==="sample"),
    denied(fs.stat(root+"/other")),
    denied(fs.writeFile(selected,"changed")),
    denied(fs.readdir(root)),
    denied(fs.stat(selected+"/../other")),
  ]);
  result.set(checks.every(Boolean) ? "delivered only" : checks.join("/"));
}
mount(()=><View>
  <RichEditor testID="doc" style={{height:120}}
    onPasteFiles={enabled() ? e=>receive(e).catch(err=>result.set(String(err.code))) : undefined}/>
  <View testID="enable" onPress={()=>enabled.set(true)}/>
  <Text>{result()}</Text>
</View>);
