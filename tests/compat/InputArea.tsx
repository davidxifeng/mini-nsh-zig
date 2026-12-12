import { mount, signal, Text, View } from "nsh";
import { Input } from "nsh/base";

const value = signal("");
const size = signal("waiting");
const submits = signal(0);
const extent = signal(40);
const wide = signal(false);
const send = signal(false);
let first = 0;
mount(() => <View>
  <Input testID="notes" value={value()} multiline autoCorrect={false}
    style={{width:wide()?500:105, height:extent(), padding:4, fontSize:15, fontFamily:"Menlo"}}
    onContentSizeChange={({size:e}) => {
      if (!first) first = e.height;
      size.set(e.height > first ? "wrapped" : "single");
      extent.set(Math.max(40,e.height+8));
    }}
    onChange={e => value.set(e.value)}
    onSubmit={() => submits.set(submits()+1)}
    submitBehavior={send()?"submit":"newline"}/>
  <Text>{size()} lines {value().split("\n").length} sends {submits()}</Text>
  <View testID="send" onPress={() => send.set(true)}/>
  <View testID="wide" onPress={() => wide.set(true)}/>
</View>);
