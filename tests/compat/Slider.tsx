import { mount, signal, View, Text } from "nsh";
import { Slider, type SliderValue } from "nsh/base";
const value = signal(20);
const changes = signal(0), ends = signal(0), last = signal<SliderValue>(0);
const parts = { trackClass: "h-6 justify-center", indicatorClass: "h-1 bg-black",
  rangeClass: "bg-white", thumbClass: "size-3 bg-white" };
function finish(e: {value: SliderValue}) {
  last.set(e.value);
  ends.update(n => n + 1);
}
mount(() => <View style={{width: 200}}>
  <Slider {...parts} testID="seek" value={value()} step={5} accessibilityLabel="Seek"
    onChange={e => { changes.update(n => n + 1); value.set(Number(e.value)); }} onChangeEnd={finish}/>
  <Slider {...parts} testID="pair" defaultValue={[50, 50]} onChangeEnd={finish}/>
  <Slider {...parts} testID="fixed" value={30} onChangeEnd={finish}/>
  <Slider {...parts} testID="disabled" disabled value={0} onChangeEnd={finish}/>
  <Slider testID="volume" axis="vertical" min={1} max={1000} scale="logarithmic" defaultValue={10}
    trackClass="w-6 h-24 items-center" indicatorClass="w-1 h-full" thumbClass="size-3" onChangeEnd={finish}/>
  <Text>Seek {value()} changes {changes()}</Text>
  <Text>End {String(last())} count {ends()}</Text>
</View>);
