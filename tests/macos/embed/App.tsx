import { mount, signal, Storage, View, windowSize, Text } from "nsh";
import { Input } from "nsh/base";

// Two copies of the same archive use identical node IDs and storage keys.
const value = signal("loading");
Storage.getItem("draft").then(text => value.set(text ?? "empty"));
function save(text: string) {
  value.set(text);
  Storage.setItem("draft", text);
}
mount(() => <View style={{flex: 1, backgroundColor: "#e12525"}} accessibilityLabel="fill" role="group">
  <View style={{height: 28}} role="button" accessibilityLabel={"press " + value()} onPress={() => save(value() + "+")}>
    <Text>{value()}</Text>
  </View>
  <Input accessibilityLabel="draft" style={{height: 32}} onChange={e => save(e.value)}/>
  <Text accessibilityLabel={"width " + windowSize().width}>Width {windowSize().width}</Text>
</View>);
