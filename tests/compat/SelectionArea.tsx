import { mount, signal, Text, View } from "nsh";
import { TextView } from "nsh/base";

const enabled = signal(true), tail = signal("two");
mount(() => <View>
  <View testID="card" selectable={enabled()} style={{gap:8}}>
    <Text testID="first" style={{height:24}}>one🌸</Text>
    <View selectable><Text style={{height:24}}><Text class="font-bold">桜</Text>{tail()}</Text></View>
    <Text testID="skip" class="select-none">skip</Text>
    <View class="flex-row"><Text>alpha</Text><Text>beta</Text></View>
  </View>
  <View class="select-none">
    <Text testID="single" style={{userSelect:"text",lineHeight:22}}>Solo🍎</Text>
    <Text testID="other" class="select-text">Other</Text>
  </View>
  <View testID="stream" selectable>
    <Text>Message</Text><Text>{tail()}</Text>
  </View>
  <TextView testID="blocks" selectable markdown={"First **block**\n\nNext block"}/>
  <View testID="toggle" onPress={() => enabled.set(!enabled())}/>
  <View testID="append" onPress={() => tail.set(tail()+"!")}/>
  <View testID="replace" onPress={() => tail.set("changed")}/>
</View>);
