import { mount, signal, Text, View, type ViewRef, type TextRef } from "nsh";
import { setAccessibilityFocus, announce } from "nsh/accessibility";
import { TextView } from "nsh/base";

const enabled = signal(true), tail = signal("two");
let first: TextRef | null = null, card: ViewRef | null = null, stream: ViewRef | null = null;
mount(() => <View>
  <View testID="card" ref={v => card=v} selectable={enabled()} style={{gap:8}}>
    <Text testID="first" ref={v => first=v} style={{height:24}}>one🌸</Text>
    <View selectable><Text style={{height:24}}><Text class="font-bold">桜</Text>{tail()}</Text></View>
    <Text testID="skip" class="select-none">skip</Text>
    <View class="flex-row"><Text>alpha</Text><Text>beta</Text></View>
  </View>
  <View class="select-none">
    <Text testID="single" style={{userSelect:"text",lineHeight:22}}>Solo🍎</Text>
    <Text testID="other" class="select-text">Other</Text>
  </View>
  <View testID="stream" ref={v => stream=v} selectable>
    <Text>Message</Text><Text>{tail()}</Text>
  </View>
  <TextView testID="blocks" selectable markdown={"First **block**\n\nNext block"}/>
  <View testID="all" onPress={() => {
    first?.selectAll();
    announce("Selected article");
    if (card) setAccessibilityFocus(card);
  }}/>
  <View testID="clear" onPress={() => first?.clearSelection()}/>
  <View testID="otherClear" onPress={() => stream?.clearSelection()}/>
  <View testID="toggle" onPress={() => enabled.set(!enabled())}/>
  <View testID="append" onPress={() => tail.set(tail()+"!")}/>
  <View testID="replace" onPress={() => tail.set("changed")}/>
</View>);
