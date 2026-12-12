import { colorScheme, effect, locale, mount, setColorScheme, signal, Text, View } from "nsh";
import { Window } from "nsh/desktop";

setColorScheme("dark");
const changes = signal(0);
effect(() => { colorScheme(); changes.set(changes.peek() + 1); });
function side() {
  return <View style={{flex:1}}><Text>{"panel " + colorScheme()}</Text></View>;
}
mount(() => <Window id="main" activate={false}>
  <View style={{flex:1}}>
    <Text testID="open" onPress={() => Window.open(side, {id:"side", kind:"panel", activate:false})}>Open</Text>
    <Text testID="light" onPress={() => setColorScheme("light")}>Light</Text>
    <Text testID="system" onPress={() => setColorScheme("system")}>System</Text>
    <Text>{"main " + colorScheme()}</Text>
    <Text>{locale()}</Text>
    <Text>{"changes " + changes()}</Text>
    <View testID="variant" class="dark:bg-black bg-white dark:hover:bg-blue-600 w-4 h-2" />
    <View testID="tile" class="w-4 h-2 bg-background" />
  </View>
</Window>);
