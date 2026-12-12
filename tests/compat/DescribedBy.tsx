import { mount, signal, Text, View, type ViewRef } from "nsh";
import { Button, Input } from "nsh/base";

const line = signal<ViewRef>();
const alternate = signal<ViewRef>();
const step = signal(0);
mount(() => <View>
  <Input testID="field" accessibilityLabel="Amount" keyboardType="decimal-pad"
    multiline={step() < 2} style={{height:52}}
    accessibilityDescription={step() ? "Updated!" : "Default"}
    accessibilityHint={step() ? "Tap" : undefined}
    accessibilityDescribedBy={step() === 3 ? alternate() : step() >= 4 ? null : line()}/>
  <Button testID="advance" onPress={() => step.set(step()+1)}
    accessibilityDescribedBy={line()}>Next</Button>
  <If when={step() < 2}>
    <View ref={line}>
      <Text>{step() ? "Use a decimal" : "Enter amount"}</Text>
      <View accessibilityElementsHidden><Text>Decorative</Text></View>
      <View accessibilityLabel={step() ? "USD" : "EUR"}><Text>Ignored</Text></View>
    </View>
  </If>
  <View ref={alternate} accessibilityElementsHidden>
    <Text>Range</Text><Text accessibilityElementsHidden>0–2</Text>
  </View>
</View>);
