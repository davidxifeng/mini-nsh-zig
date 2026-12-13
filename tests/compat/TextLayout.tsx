import { Text, View, mount, signal, type TextLayoutLine } from "nsh";
const title=signal("Fox🦊"), plain=signal(""), styled=signal(""), rich=signal("");
let calls=0;
function describe(lines: TextLayoutLine[]) {
  return lines.every(line=>line.ascender>0 && line.descender>=0 && line.capHeight>0 && line.xHeight>0 &&
    line.bounds.size.width>0 && line.bounds.size.height>0 && Number.isFinite(line.bounds.origin.y))
    ? lines.map(l=>l.text.trim()).join("|") : "bad metrics";
}
mount(() => <View>
  <Text style={{width:200,height:64}} onTextLayout={e=>plain.set(++calls+" "+describe(e.lines))}>{title()}{"\n尾"}</Text>
  <Text style={{width:200,height:64,lineHeight:20,textAlign:"center"}} onTextLayout={e=>styled.set(describe(e.lines))}>Two{"\nlines"}</Text>
  <Text style={{width:200,height:50}} onTextLayout={e=>rich.set(describe(e.lines))}>A<Text class="font-bold">B</Text></Text>
  <Text>plain {plain()}</Text><Text>styled {styled()}</Text><Text>rich {rich()}</Text>
  <View testID="change" onPress={()=>title.set("桜")}><Text>Change</Text></View>
</View>);
