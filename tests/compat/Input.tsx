import { Input as Legacy, Text, View, mount, signal } from "nsh";
import { Input } from "nsh/base";

const query = signal("start");
const status = signal("idle");
const result = signal("none");
mount(() => <View>
  <Input ref={ref => { ref?.focus(); ref?.setSelection(0,3); }} testID="query" value={query()} maxLength={4} placeholder="Find" autoFocus
    onChange={({ value }) => query.set(value.toUpperCase())}
    onFocus={() => status.set("searching")} onBlur={() => status.set("idle")}
    submitBehavior="submit" onSubmit={({text}) => result.set("find " + text)} />
  <Input testID="rename" defaultValue="draft"
    onFocus={() => status.set("renaming")} onBlur={() => status.set("lost")}
    onSubmit={({text}) => result.set("rename " + text)} />
  <Legacy ref={ref => ref?.setSelection(0)} testID="legacy" onChange={value => result.set("legacy " + value)} />
  <Text>{query()}</Text><Text>{status()}</Text><Text>{result()}</Text>
</View>);
