import { keymap, mount, signal, View, Text } from "nsh";
import { Dialog, Button, Input } from "nsh/base";
import { Window } from "nsh/desktop";

function Panel() {
  const open = signal(true);
  const nested = signal(false);
  const result = signal("idle");
  keymap.bind("mod+r", () => result.set("dialog command"));
  keymap.bind("mod+r", () => result.set("field command"), {forFocus:true});
  return <View testID="side" style={{flex:1}}>
    <Input testID="outside"/>
    <Text>{result()}</Text>
    <Text onPress={() => open.set(true)}>Reopen side</Text>
    <Dialog open={open()} onOpenChange={e => open.set(e.open)}
      animation="none" accessibilityLabel="Side" class="m-auto w-64 h-64" backdropClass="bg-transparent">
      <Input testID="side-field" />
      <Button testID="more" onPress={() => nested.set(true)}>Nested</Button>
      <Dialog open={nested()} onOpenChange={e => nested.set(e.open)} role="alertdialog"
        animation="none" accessibilityLabel="Confirm" class="m-auto w-48 h-32" backdropClass="bg-transparent">
        <Button testID="confirm" onPress={() => nested.set(false)}>Confirm</Button>
      </Dialog>
    </Dialog>
  </View>;
}
function Main() {
  const open = signal(false);
  return <View>
    <Text onPress={() => Window.open(Panel,{id:"side",kind:"panel",activate:false})}>Open side</Text>
    <Text onPress={() => open.set(true)}>Open main</Text>
    <Text onPress={() => Window.get("side")?.close()}>Close side</Text>
    <Dialog open={open()} onOpenChange={e => open.set(e.open)} animation="none"
      accessibilityLabel="Main" class="m-auto w-64 h-64" backdropClass="bg-transparent">
      <Input testID="first" />
      <Input testID="last" />
    </Dialog>
  </View>;
}
mount(() => <Window id="main" activate={false}><Main /></Window>);
