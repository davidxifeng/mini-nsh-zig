import { mount, signal, Text, View, type LayoutEvent, type ViewRef } from "nsh";
const width = signal(80), color = signal(false), visible = signal(true), enabled = signal(false);
const count = signal(0), late = signal(0), measured = signal(0), frame = signal("");
const node = signal<ViewRef | null>(null);
const optional = {
  get onLayout() { return enabled() ? () => late.update(n => n + 1) : undefined; },
};
function layout({bounds: {origin, size}}: LayoutEvent) {
  count.update(n => n + 1);
  frame.set([origin.x, origin.y, size.width, size.height].join(","));
  if (size.width === 80) width.set(100);
  node()!.measure().then(m => measured.set(m?.bounds.size.width ?? -1));
}
mount(() => <View>
  <View class="flex-row">
    <View style={{width:12, height:32}}/>
    <If when={visible()}>
      <View ref={node} onLayout={layout} style={{width:width(), height:32, opacity:color() ? 0.8 : 1}}/>
    </If>
  </View>
  <View {...optional} style={{height:12}}/>
  <Text>{frame()} calls {count()} measured {measured()} late {late()}</Text>
  <Text testID="resize" onPress={() => width.set(132)}>Resize</Text>
  <Text testID="opacity" onPress={() => color.set(!color())}>Opacity</Text>
  <Text testID="toggle" onPress={() => visible.set(!visible())}>Toggle</Text>
  <Text testID="listen" onPress={() => enabled.set(!enabled())}>Listen</Text>
</View>);
