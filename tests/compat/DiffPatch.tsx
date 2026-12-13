import { mount, signal, View, Text } from "nsh";
import { DiffView, type DiffViewRef } from "nsh/base";

const input="diff --git a/old b/new\nrename from old\nrename to new\n"+
  "--- a/old\n+++ b/new\n@@ -9,1 +7,1 @@ first\n-x\n+y\n@@ -20 +24 @@ second\n-a\n+b\n\\ No newline at end of file\n"+
  "diff --git a/bin b/bin\nnew file mode 100644\nBinary files /dev/null and b/bin differ\n";
let ref!:DiffViewRef;
const patch=signal(input),result=signal("");
const read=async()=>{
  const info=await ref.lineInfo("new",1);
  const files=await ref.files();
  result.set(files.map(f=>[f.path,f.oldPath,f.status,f.binary,f.collapsed].join(":")).join(" ")+"/"+info?.number);
};
mount(()=><View>
  <DiffView ref={r=>{if (r)ref=r}} patch={patch()} style={{width:380,height:160}}/>
  <Text>{result()}</Text>
  <View testID="close" onPress={()=>ref.collapseFile("new")}/>
  <View testID="change" onPress={()=>patch.set(input.replace("+y","+Y"))}/>
  <View testID="read" onPress={read}/>
  <View testID="jump" onPress={()=>ref.goToHunk(0)}/>
  <View testID="bad" onPress={()=>patch.set("@@ -1 +1 @@\n-x\n")}/>
</View>);
