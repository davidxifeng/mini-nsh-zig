import { mount, View, Text, signal } from "nsh";
import { Calendar, type CalendarEntry } from "nsh/base";

let draws = 0, matches = 0;
const report = signal("");
function disabled(date:string) {
  matches++;
  return date === "2026-10-31" || date === "2026-11-01";
}
function draw(entry:CalendarEntry) {
  if (entry.kind === "day") draws++;
  return <Text>{String(entry.value)}</Text>;
}
mount(()=><View>
  <Calendar defaultValue="2026-10-30" itemClass="focus:opacity-50"
    disabledMatcher={disabled} renderItem={draw} />
  <View testID="read" onPress={()=>report.set(`draws ${draws} matches ${matches}`)}>
    <Text>{report()}</Text>
  </View>
</View>);
