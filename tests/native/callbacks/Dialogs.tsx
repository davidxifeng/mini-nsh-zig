import { mount, signal, Text, View } from "nsh";
import { Window, currentWindow } from "nsh/desktop";
import { AlertDialog } from "nsh/base";
import { Calls } from "callback-probe";

const log = signal("ready");
function ask(id: string) {
  const record = (name: string, result: string) => log.update(s => s + " " + name + "=" + result);
  Calls.ask(id, false, result => record(id, result));
  Calls.ask(id + "Sheet", true, result => record(id + "Sheet", result));
  if (id === "main") {
    void AlertDialog.show({title:"JS", actions:[{id:"ok", label:"OK"}]})
      .then(result => record("JS", String(result.action)));
  }
}

function Page() {
  const id = currentWindow().id;
  return <View testID={id} style={{flex:1}}>
    <Text testID={id+"-ask"} onPress={() => ask(id)}>Ask</Text>
    <If when={id === "main"}>
      <Text testID="open" onPress={() => Window.open(Page,{id:"side",kind:"panel",activate:false})}>Panel</Text>
      <Text testID="close" onPress={() => Window.get("side")?.close()}>Close</Text>
      <Text>{log()}</Text>
    </If>
  </View>;
}
mount(() => <Window id="main" activate={false}><Page /></Window>);
