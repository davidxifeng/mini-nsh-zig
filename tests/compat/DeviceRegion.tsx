import { locale, localeSettings, mount, Text, View } from "nsh";
import { localeSettings as read } from "nsh/device";
import { setLocale } from "nsh/i18n";

const initial = read();
if (initial !== localeSettings() || !Object.isFrozen(initial.languages)) throw Error("initial settings");
function current() {
  const s = read();
  return [locale(), s.languages.join(), s.timeZone, s.hourCycle, s.firstDayOfWeek, s.measurementSystem, s.temperatureUnit].join(" ");
}
mount(() => <View>
  <Text>{current()}</Text>
  <Text onPress={()=>setLocale("ja-JP")}>Japanese</Text>
  <Text onPress={()=>setLocale(null)}>Reset</Text>
</View>);
