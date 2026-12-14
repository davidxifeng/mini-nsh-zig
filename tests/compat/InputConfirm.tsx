import { mount, View, Text, signal } from "nsh";
import { Input } from "nsh/base";

const log = signal("");
function record(tag: string) { log.set(log() + tag); }
function submit({ text }: { text: string }) { record("[" + text + "]"); }
mount(() => <View>
  <Input testID="line" defaultValue="桜" submitBehavior="submit" onSubmit={submit}
    onKeyPress={e => { if (e.key === "Enter") record(e.key); }} onBlur={() => record("B")}
    onCompositionChange={e => record(e.composing ? "+" : "-")}/>
  <Input testID="blur" defaultValue="ok" submitBehavior="blurAndSubmit" onSubmit={submit}
    onBlur={() => record("B")}/>
  <Input testID="quiet" submitBehavior="submit" onBlur={() => record("B")}/>
  <Input testID="notes" multiline onSubmit={submit}/>
  <Input testID="send" multiline defaultValue="漢" submitBehavior="submit" onSubmit={submit}/>
  <Input testID="locked" readonly onSubmit={submit}/>
  <Input testID="secret" masked defaultValue="x" onSubmit={() => record("S")}/>
  <Text>Actions {log()}</Text>
</View>);
