import { mount, View, Text, signal, type InputRef } from "nsh";
import { Input } from "nsh/base";

const value = signal("桜");
const log = signal("");
const locked = signal(false);
let ref!: InputRef;
function record(tag: string) { log.set(log() + tag); }
mount(() => <View>
  <Input testID="ime" ref={ref} value={value()} readonly={locked()} style={{height:44}}
    onChange={e => { value.set(e.value); record("C"+e.value); }}
    onSubmit={() => record("S")} submitBehavior="submit"
    onCompositionChange={e => record(e.composing ? "+"+e.text : "-")}/>
  <View testID="rewrite" onPress={() => value.set("stale")}/>
  <View testID="commit" onPress={() => ref.commitComposition()}/>
  <View testID="lock" onPress={() => locked.set(true)}/>
  <Text>Trace {log()}</Text>
</View>);
