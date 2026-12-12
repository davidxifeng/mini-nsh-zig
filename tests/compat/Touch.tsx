import { mount, signal, Text, View, type GestureResponderEvent } from "nsh";

const log = signal(""), enabled = signal(true), show = signal(true);
let active = 0, target = 0, start = 0;
function append(s: string) { log.update(old => old + s); }
function check(e: GestureResponderEvent, lifted: boolean) {
  if (e.nativeEvent !== e || e.changedTouches.length !== 1 ||
      e.touches.length !== (lifted ? 0 : 1) || e.pointerType !== "mouse" ||
      e.pressure !== (lifted ? 0 : 0.5) || e.changedTouches[0].target !== target ||
      e.identifier !== active || e.target !== target || e.coalesced.length !== 0 ||
      e.locationX !== e.pageX - 20 || e.locationY !== e.pageY - 10)
    throw Error("bad mouse payload");
}
const props = {
  get onTouchMove() {
    return enabled() ? (e: GestureResponderEvent) => {
      check(e, false);
      append("m" + e.locationX + "," + e.locationY + "@" + (e.timestamp - start));
      if (e.modifiers.shift) e.stopPropagation();
    } : undefined;
  }
};
mount(() => <View>
  <View style={{paddingLeft:20,paddingTop:10}} onTouchStart={() => append("S")}
    onTouchMove={() => append("M")} onTouchEnd={() => append("E")} onTouchCancel={() => append("C")}>
    <If when={show()}>
    <View {...props} onTouchStart={e => {
      if (active === e.identifier) throw Error("stale identifier");
      active = e.identifier; target = e.target; start = e.timestamp;
      check(e, false);
      append(e.modifiers.alt && e.modifiers.platform ? "a" : "s");
    }} onTouchEnd={e => { check(e, true); append("e"); }}
      onTouchCancel={e => { check(e, true); append("c"); }}>
      <View testID="child" style={{width:100,height:80}}/>
    </View>
    </If>
  </View>
  <Text testID="remove" onPress={() => show.set(false)}>Remove</Text>
  <Text testID="toggle" onPress={() => enabled.set(!enabled())}>Toggle</Text>
  <Text>{log()}</Text>
</View>);
