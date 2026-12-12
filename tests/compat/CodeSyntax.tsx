import { View, signal, mount, setColorScheme } from "nsh";
import { TextView } from "nsh/base";
const code = signal("const a = 2;\nlet b = ");
const lang = signal("ts title=\"demo.ts\"");
const custom = signal(false);
setColorScheme("light");
mount(() => <View style={{width:420,backgroundColor:"#ffffff"}}>
  <TextView testID="preview" selectable styles={{codeBlockCode:{fontSize:16,color:"#233344"}}}
    document={{blocks:[{type:"codeBlock",language:lang(),code:code(),
      content:custom() ? [{type:"textStyle",color:"#bb3366",content:[{type:"text",text:code()}]}] : undefined}]}}/>
  <TextView testID="markdown" markdown={"~~~rust\nlet msg = \"🍎\"; // 桜\n~~~"}/>
  <View testID="append" onPress={() => code.set(code() + "3;\n// end")}/>
  <View testID="custom" onPress={() => custom.set(!custom())}/>
  <View testID="dark" onPress={() => setColorScheme("dark")}/>
  <View testID="replace" onPress={() => code.set("const value = 9;")}/>
  <View testID="disable" onPress={() => lang.set("")}/>
</View>);
