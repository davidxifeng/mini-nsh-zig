import { Text, View, mount, signal, windowSize } from "nsh";
import { Window, currentWindow, isAvailable, titleBar, windows } from "nsh/desktop";

const title = signal("Studio");
function App() {
  const win = currentWindow();
  if (!isAvailable || !win.main || Window.get("main") !== win ||
      windows()[0] !== win || Window.get("pet") !== null) throw Error("window identity");
  return <View>
    <View onPress={() => title.set("Project")} testID="rename">
      <Text>{win.id} {windowSize().width}x{windowSize().height} {titleBar().height}</Text>
    </View>
    <View testID="system" onPress={() => win.set({title:"Editor", titleBar:{style:"system"}})}>
      <Text>System bar</Text>
    </View>
  </View>;
}
mount(() => <Window id="main" title={title()} defaultSize={{width:1180,height:760}}
  minSize={{width:760,height:520}} titleBar={{style:"hidden",height:48}} activate={false}>
  {App}
</Window>);
