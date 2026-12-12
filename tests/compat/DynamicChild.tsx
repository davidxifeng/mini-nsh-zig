import { View, Text, mount, signal, cleanup } from "nsh";
const mode = signal(0), count = signal(0), disposed = signal("");
function Pane(props:{id:string}) {
  const local = signal(0);
  const name = props.id;
  cleanup(() => disposed.set(disposed.peek()+name));
  return <View testID={name} onPress={() => local.set(local()+1)}>
    <Text>{name}/{local()}/{count()}</Text>
  </View>;
}
function body() {
  const n = mode();
  if (n === 2) return null;
  return <Pane id={n ? "edit" : "split"}/>;
}
mount(() => <View>
  <Text>top</Text>
  {body()}
  <Text>tail</Text>
  <View>{() => mode() === 1 ? <Text>active</Text> : null}</View>
  <View testID="switch" onPress={() => mode.set((mode()+1)%3)}/>
  <View testID="tick" onPress={() => count.set(count()+1)}/>
  <Text>disposed/{disposed()}</Text>
</View>);
