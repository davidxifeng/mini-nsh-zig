import {cleanup, mount, signal, Text, View, Input, windowSize} from "nsh";
import {currentWindow, Window, windows} from "nsh/desktop";

const count = signal(0);
const commits = signal(0);
const closes = signal(0);
function panel() {
  const win = currentWindow();
  cleanup(() => commits.update(n => n + 1));
  return <View testID="panel-body" style={{flex:1}}>
    <Text>{win.id} {windowSize().width}x{windowSize().height} {count()}</Text>
    <Text>{win.state()?.visible ? "Shown" : "Pending"} {win.state()?.focused ? "focused" : "inactive"}</Text>
    <Input accessibilityLabel="Panel field" />
    <Text onPress={() => count.update(n => n + 1)}>Increment</Text>
    <Text onPress={() => {
      win.set({title:"Updated",pointerEvents:"none"});
      win.setBounds({size:{width:360,height:220}});
    }}>Resize</Text>
    <Text onPress={() => Window.open(() => <Text>Child</Text>,{id:"nested",parent:win,kind:"panel"})}>Child window</Text>
  </View>;
}
function open() {
  const w = Window.open(panel, {id:"pop",kind:"popup",title:"Sample",closeOnBlur:true,closeOnEscape:true,
    defaultSize:{width:300,height:180},level:"floating"});
  w.focus();
  w.on("close", () => closes.update(n => n + 1));
}
mount(() => <Window id="main" title="Main" activate={false}>
  <View testID="body" style={{flex:1}}>
    <Text>{Window.get("main")?.state()?.visible ? "Main shown" : "Awaiting main"}</Text>
    <Text>main {windowSize().width}x{windowSize().height} {count()}</Text>
    <Text>{windows().length}/{commits()}/{closes()}</Text>
    <Text onPress={open}>Open</Text>
    <Text onPress={() => Window.get("pop")?.hide()}>Hide</Text>
    <Text onPress={() => Window.get("pop")?.show()}>Show</Text>
    <Text onPress={() => Window.get("pop")?.close()}>Close</Text>
    <Text onPress={() => {
      try { Window.open(() => { throw Error("render"); },{id:"pop",kind:"popup"}); }
      catch (e) { if (String(e) !== "Error: render") throw e; }
      open();
    }}>Recover</Text>
  </View>
</Window>);
