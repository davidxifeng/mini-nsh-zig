import { colorScheme, mount, setColorScheme, Text, View } from "nsh";
import { Window } from "nsh/desktop";

setColorScheme("dark");
function side() {
  return <View style={{flex:1}}><Text>{"panel " + colorScheme()}</Text></View>;
}
mount(() => <Window id="main" activate={false}>
  <View style={{flex:1}}>
    <Text testID="open" onPress={() => Window.open(side, {id:"side", kind:"panel", activate:false})}>Open</Text>
    <Text testID="light" onPress={() => setColorScheme("light")}>Light</Text>
    <Text testID="system" onPress={() => setColorScheme("system")}>System</Text>
    <Text>{"main " + colorScheme()}</Text>
  </View>
</Window>);
