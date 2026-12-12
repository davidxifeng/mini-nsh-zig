import { mount, signal, Text, View } from "nsh";
import { Window, currentWindow } from "nsh/desktop";
import { AlertDialog } from "nsh/base";

const log = signal("ready");
function ask(title:string) {
  void AlertDialog.show({title, actions:[{id:"ok",label:"OK"},{id:"back",label:"Cancel",role:"cancel"}]})
    .then(({action}) => log.update(s => s+" "+title+"="+action));
}
function Page() {
  const id = currentWindow().id;
  return <View testID={id} style={{flex:1}}>
    <Text testID={id+"-ask"} onPress={() => { ask(id+"1"); ask(id+"2"); }}>Ask</Text>
    <If when={id === "main"}>
      <Text testID="open" onPress={() => Window.open(Page,{id:"side",kind:"panel",activate:false})}>Panel</Text>
      <Text testID="popup" onPress={() => Window.open(Page,{id:"float",kind:"popup",activate:false})}>Popup</Text>
      <Text testID="close" onPress={() => Window.get("side")?.close()}>Close</Text>
      <Text>{log()}</Text>
    </If>
  </View>;
}
mount(() => <Window id="main" activate={false}><Page /></Window>);
