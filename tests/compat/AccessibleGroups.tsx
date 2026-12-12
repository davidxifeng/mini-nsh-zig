import {mount, signal, Text, View} from "nsh";
const count = signal(0), focused = signal(false), enabled = signal(true);
mount(() => <View>
  <View testID="details" accessible={enabled()}>
    <Text>Choose</Text>
    <View>
      <Text>{count() ? "next" : "first"}</Text>
      <Text accessibilityElementsHidden>ignored</Text>
      <View testID="orb" accessible role="button" focusable={enabled()}
        onFocus={() => focused.set(true)} onBlur={() => focused.set(false)}
        onPress={() => count.set(count()+1)}>
        <Text>Voice</Text><Text>assistant</Text>
      </View>
    </View>
  </View>
  <View testID="disable" accessible={false} onPress={() => enabled.set(!enabled())}>
    <Text>Toggle</Text>
  </View>
  <Text>{focused() ? "focused" : "blurred"} {count()}</Text>
</View>);
