import { safeArea, safeAreaInsets, keyboardFrame, signal, Text, View, mount, effect } from "nsh";
import { NavPage, NavStack, Dialog, createNavStack, type Edges } from "nsh/base";
const stack = createNavStack(["content"]);
const show = signal(true);
const reads = signal(0);
const frame = (e: Edges) => [e.left,e.top,e.right,e.bottom].join("/");
function Probe({name}: {name:string}) {
  const area = safeAreaInsets();
  return <Text testID={name}>{name} {frame(area())}</Text>;
}
mount(() => {
  effect(() => { keyboardFrame(); reads.update(n => n+1); });
  return <View style={{flex:1}}>
    <Text>Surface {frame(safeArea())}</Text>
    <Probe name="Root" />
    <Text>Keyboard {keyboardFrame().height}/{keyboardFrame().duration} reads {reads()}</Text>
    <Text testID="toggle" onPress={() => show.set(!show())}>Toggle</Text>
    <NavStack state={stack}>{() => <NavPage>
      <Probe name="Page" />
      <Dialog open={show()}><Probe name="Modal" /></Dialog>
    </NavPage>}</NavStack>
  </View>;
});
