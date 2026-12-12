import { mount, signal, View, Text, colorScheme, token, setColorScheme, setTheme } from "nsh";

const checked = signal(false);
const start = token("title");
const update = () => {
  setTheme({ cssVars: { theme: { radius: "13px", title: "#a0b1c2", panel: "#00bb22" } } });
  if (token("radius") !== 13) throw Error("late theme");
  try {
    setTheme({ cssVars: { light: { problem: "var(--unknown)" } } });
  } catch (error) {
    checked.set(error instanceof TypeError && error.message.includes("problem"));
  }
};
mount(() => <View>
  <View class="bg-panel rounded-(--radius)" style={{ width: 48, height: 48 }}/>
  <View testID="toggle" onPress={() => setColorScheme("light")}>
    <Text>{colorScheme()} {String(token("title"))} {token("radius")}</Text>
  </View>
  <View testID="set" onPress={update}><Text>{String(start)} {String(checked())}</Text></View>
  <View testID="restore" onPress={() => setTheme(null)}><Text>Restore</Text></View>
</View>);
