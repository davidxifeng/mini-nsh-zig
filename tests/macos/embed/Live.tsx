import { keymap, mount, signal, Text, View } from "nsh";
import { Input } from "nsh/base";

const keys = signal(0);
const visits = signal(0);
const exits = signal(0);
const wheels = signal(0);
const frames = signal(0);
const gestures = signal("");
const record = (event: string) => gestures.update(log => log + event);
keymap.bind("mod+k", () => keys.update(n => n + 1));
function tick() {
  frames.update(n => n + 1);
  if (frames() < 30) requestAnimationFrame(tick);
}
mount(() => <View style={{flex: 1, padding: 16, gap: 10, backgroundColor: "#F1F4FC"}}>
  <Text style={{fontSize: 18, color: "#17233F"}}>NSH · AppKit</Text>
  <Input accessibilityLabel="draft" placeholder="Tab · 输入" style={{height: 32, backgroundColor: "white"}}
    onFocus={() => visits.update(n => n + 1)} onBlur={() => exits.update(n => n + 1)} />
  <Text accessibilityLabel={"focus " + visits() + "/" + exits()}>焦点 {visits()} / {exits()}</Text>
  <Text accessibilityLabel={"keys " + keys()}>快捷键 {keys()}</Text>
  <View accessibilityLabel={"wheel " + wheels()} role="group"
    onWheel={() => wheels.update(n => n + 1)}
    onPinchStart={e => record("p" + e.scale)} onPinchEnd={e => record("P" + e.scale)}
    onRotationStart={e => record("r" + e.rotation)} onRotationEnd={e => record("R" + e.rotation)}
    style={{height: 38, backgroundColor: "#D5E4FF"}}>
    <Text accessibilityLabel={"gestures " + (gestures() || "idle")}>滚动 {wheels()} {gestures()}</Text>
  </View>
  <View style={{height: 6, width: frames() * 7, backgroundColor: "#264BAF"}}/>
  <Text accessibilityLabel={"frames " + frames()}>动画帧 {frames()}</Text>
</View>);
requestAnimationFrame(tick);
