import { View, mount, signal } from "nsh";
import { Editor } from "nsh/base";

const visible = signal(true);
mount(() => <View style={{backgroundColor:"#ffffff"}}>
  <Editor testID="lines" style={{height:145,width:300}} lineHeight={20} language="ts"
    defaultValue={"🍎\n  block\n\n\t\tchild\nend\n"}
    styles={{activeLine:{backgroundColor:"#eff6ff"},indentGuide:{backgroundColor:"#6b7280"}}}
    showWhitespaces={visible()} lineNumbers={visible()} activeLine={visible()} indentGuides={visible()}/>
  <Editor testID="wrap" style={{height:120,width:180}} tabSize={4} softWrap
    defaultValue={"    abcdefghij klmnopqrs\nnext"}/>
  <View testID="toggle" onPress={() => visible.set(!visible())}/>
</View>);
