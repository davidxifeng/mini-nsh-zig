import { Image, mount, signal, Text, View } from "nsh";
import { Button, Input } from "nsh/base";

const active = signal(false);
mount(() => <View>
  <Text testID="heading" role="header">{active() ? "Open" : "Closed"}</Text>
  <Button testID="trigger" accessibilityState={{selected:active(),expanded:active()}}
    accessibilityDescription="Choose a model" onPress={() => active.set(!active())}>
    <Image src="sf:star" testID="icon" accessibilityElementsHidden style={{width:20,height:20}}/>
    <Text>{active() ? "Hide" : "Show"}</Text>
  </Button>
  <View testID="group" accessibilityElementsHidden={active()}>
    <Text testID="hint">Options</Text>
  </View>
  <Button testID="tab" selected={active()} role="tab" accessibilityLabel="Mode"><Text>Tab</Text></Button>
  <View testID="row" role="button" accessibilityState={{disabled:active()}} accessibilityLabel="Row"/>
  <View testID="box" role="checkbox" accessibilityState={{checked:active() ? true : "mixed"}}/>
  <Input testID="field" accessibilityLabel="Name" accessibilityState={{invalid:!active()}}/>
</View>);
