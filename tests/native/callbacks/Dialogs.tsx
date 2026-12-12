import { colorScheme, locale, mount, setColorScheme, signal, Text, View } from "nsh";
import { Window, currentWindow, Menu, Tray } from "nsh/desktop";
import { AlertDialog } from "nsh/base";
import { Calls } from "callback-probe";

const systemLocale = locale();
const settings = signal("before");
// Install once so language changes cannot be masked by a JS re-publication.
Menu.setApplicationMenu([{label:"Probe", submenu:[
  {role:"about"}, {role:"hide", label:"Custom hide"}, {role:"showAll"},
  {label:"Choose", onSelect:() => settings.set("chosen")},
]}]);
Tray.set({title:[{text:"Probe"}], menu:[{role:"paste"}]});
async function configure(mode: string, tag: string) {
  await Calls.configure(mode, tag);
  settings.set(tag ? await Calls.settings() : "reset");
}

const log = signal("ready");
function ask(id: string) {
  const record = (name: string, result: string) => log.update(s => s + " " + name + "=" + result);
  Calls.ask(id, false, false, result => record(id, result));
  Calls.ask(id + "Sheet", true, false, result => record(id + "Sheet", result));
  if (id === "main") {
    void AlertDialog.show({title:"JS", actions:[{id:"ok", label:"OK"}]})
      .then(result => record("JS", String(result.action)));
  }
}

const dismissed = signal("");
function retract() {
  for (const title of ["active", "keep", "queued", "last"]) {
    Calls.ask(title, true, title === "active" || title === "queued", result =>
      dismissed.update(s => s + title + "=" + result + " "));
  }
}

function Page() {
  const id = currentWindow().id;
  return <View testID={id} style={{flex:1}}>
    <Text testID={id+"-ask"} onPress={() => ask(id)}>Ask</Text>
    <If when={id === "main"}>
      <Text testID="open" onPress={() => Window.open(Page,{id:"side",kind:"panel",activate:false})}>Panel</Text>
      <Text testID="close" onPress={() => Window.get("side")?.close()}>Close</Text>
      <Text testID="retract" onPress={retract}>Retract</Text>
      <Text>{dismissed() + "end"}</Text>
      <Text testID="dark" onPress={() => { void configure("dark", "zh_Hans_CN"); }}>Dark</Text>
      <Text testID="light" onPress={() => {
        setColorScheme("light");
        void Calls.settings().then(value => settings.set(value));
      }}>Light</Text>
      <Text testID="japanese" onPress={() => { void configure("light", "ja_JP"); }}>Japanese</Text>
      <Text testID="traditional" onPress={() => { void configure("light", "zh_TW"); }}>Traditional</Text>
      <Text testID="fallback" onPress={() => { void configure("light", "fi_FI"); }}>Fallback</Text>
      <Text testID="reset" onPress={() => { void configure("system", ""); }}>Reset</Text>
      <Text>{colorScheme() + " " + locale()}</Text>
      <Text>{"settings " + settings()}</Text>
      <Text>{locale() === systemLocale ? "initial locale" : "new locale"}</Text>
      <Text>{log()}</Text>
    </If>
  </View>;
}
mount(() => <Window id="main" activate={false}><Page /></Window>);
