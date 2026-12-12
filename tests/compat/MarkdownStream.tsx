import { View, mount, signal } from "nsh";
import { TextView } from "nsh/base";
const start = "See [here][ref]\n\n" + "中文🍎 segment **done**\n\n".repeat(100) + "last\n\n**par";
const replies = [start,start+"tial", start+"tial**\n\n[ref]: #done",
  "Replacement\n\n~~~zig\n**literal", "Replacement\n\n~~~zig\n**literal\n~~~\n\nFinal"];
if (TextView.plainText(TextView.parse("Some *ital",{streaming:true})) !== "Some ital")
  throw Error("expected streaming emphasis");
const i = signal(0);
mount(() => <View testID="advance" onPress={() => i.set(i()+1)}>
  <TextView markdown={replies[i()]} options={{streaming:true}} />
</View>);
