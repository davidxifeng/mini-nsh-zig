import { mount, signal, Text, View } from "nsh";
const active = signal(false), count = signal(0);
function Control(props:{onAction?:()=>void}) {
  return <View onPress={()=>props.onAction?.()}><Text>Run</Text></View>;
}
function increment() { count.set(count()+1); }
mount(() => <View>
  <Control onAction={active() ? increment : undefined}/>
  <Text onPress={()=>active.set(!active())}>Toggle</Text>
  <Text>{count()+" calls"}</Text>
</View>);
