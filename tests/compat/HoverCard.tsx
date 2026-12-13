import { mount, View, Text, signal } from "nsh";
import { HoverCard } from "nsh/base";

const visible = signal(true);
const events = signal("");
const manual = signal(false);
mount(() => <View>
  <If when={visible()}>
    <HoverCard trigger={<Text testID="who" onPress={() => events.update(s => s+"!")}>Trigger</Text>}
      onOpenChange={e => events.update(s => s+e.reason+(e.open ? "+" : "-"))}
      onClose={() => events.update(s => s+"*")}>
      <Text testID="inside" onPress={() => events.update(s => s+"?")}>Preview</Text>
    </HoverCard>
  </If>
  <HoverCard openDelay={Infinity} closeDelay={Infinity} open={manual()}
    trigger={<Text testID="pin" onPress={() => manual.set(!manual())}>Pin</Text>}>
    <Text>Manual</Text>
  </HoverCard>
  <Text testID="remove" onPress={() => visible.set(false)}>Remove</Text>
  <Text>History{events()}.</Text>
</View>);
