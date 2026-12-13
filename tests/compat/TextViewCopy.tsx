import { mount, signal, Text, View } from "nsh";
import { TextView, type TextViewRef } from "nsh/base";

const result = signal("waiting");
let ref: TextViewRef;
mount(()=><View>
  <TextView testID="doc" ref={r=>{if (r) ref=r}} selectable markdown={"*repeat* and **repeat**\n\nx & y"}
    onSelectionChange={async e=>{
      const md=await ref.selectedText({format:"markdown"});
      const html=await ref.selectedText({format:"html"});
      const text=await ref.selectedText();
      if (text!==e.text) throw Error("stale selection");
      result.set(JSON.stringify([md,html]));
    }}/>
  <View testID="all" onPress={()=>ref.selectAll()}/>
  <View testID="clear" onPress={()=>ref.clearSelection()}/>
  <Text>{result()}</Text>
</View>);
