import { View, signal, mount } from "nsh";
import { Editor, type EditorRef, type EditorRange } from "nsh/base";
function range(a:number,b:number): EditorRange {
  return {start:{line:0,column:a},end:{line:0,column:b}};
}
let editor!: EditorRef;
const enabled = signal(true);
mount(() => <View style={{backgroundColor:"#ffffff"}}>
  <Editor testID="ed" ref={r => { if (r) editor = r; }} defaultValue="🍎 <tag>Hello</tag> [breath]!"
    fontSize={16} lineHeight={24} style={{height:96,width:320,padding:8,color:"#000000"}}
    scrollbarInset={{top:5,right:1,bottom:4}} classes={{overviewRuler:"w-[12px]"}}
    search={{query:"Hello"}} decorations={enabled() ? [
      {range:range(3,8),gutter:{class:"bg-green-500"},overviewRuler:{lane:"left"},label:"耳语",labelClass:"px-1 rounded bg-blue-500 text-white"},
      {range:range(3,5),gutter:{placement:"before",style:{backgroundColor:"#ff0000"}},label:"overlap"},
      {range:range(8,13),class:"text-blue-500",style:{fontWeight:"650",fontStyle:"italic"}},
      {range:range(13,19),label:"·",labelStyle:{backgroundColor:"#dddddd",paddingHorizontal:4}},
      {range:range(20,28),label:"[breath]",labelClass:"rounded bg-green-500 px-1"},
    ] : []}
    diagnostics={enabled() ? [] : [
      {range:range(3,19),message:"unsupported",severity:"warning"},
      {range:range(20,28),message:"deprecated",tags:["deprecated"]},
      {range:range(29,29),message:"end",severity:"hint",tags:["unnecessary"]},
    ]}/>
  <View testID="toggle" onPress={() => enabled.set(!enabled())}/>
  <View testID="undo" onPress={() => editor.run("undo")}/>
</View>);
