import { LayoutAnimation as L, mount, signal, Text, View, type ViewRef } from "nsh";
const width = signal(40), done = signal(0), show = signal(false), frame = signal(0);
let ref: ViewRef | null = null;
function next() {
  L.configureNext(L.create(200,"linear"), () => done.update(n => n+1));
}
mount(() => <View>
  <View testID="box" ref={r => ref = r} style={{width:width(), height:40}} onLayout={e => frame.set(e.bounds.size.width)}/>
  <Text>Layout {frame()} ends {done()}</Text>
  <Text testID="grow" onPress={() => {next(); width.set(140);}}>Grow</Text>
  <Text testID="shrink" onPress={() => {ref?.animateLayout({type:"linear",duration:100}); width.set(40);}}>Shrink</Text>
  <Text testID="toggle" onPress={() => {next(); show.set(!show());}}>Toggle</Text>
  <If when={show()}>
    <View testID="new" style={{width:100,height:40,backgroundColor:"#f33"}}><Text>New</Text></View>
  </If>
</View>);
