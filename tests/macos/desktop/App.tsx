import { mount, signal, Text, View } from "nsh";
import { Application, Menu, Window } from "nsh/desktop";

const files = signal<string[]>([]);
const actions = signal("");
const record = (event: string) => actions.update(s => s + event);
Application.setQuitMode("explicit");
Application.on("reopen", () => {
  record("R");
  Window.get("main")?.show();
  Window.get("main")?.focus();
});
Application.on("quitRequest", () => {
  if (!actions().includes("Q")) {
    record("Q");
    Application.cancelQuitRequest();
  } else Application.quit();
});
Application.on("quit", () => console.log("M5 quit"));
Menu.setApplicationMenu([{label: "Probe", submenu: [
  {label: "Choice", submenu: [
    {label: "Blocked", disabled: true, shortcut: "mod+l", onSelect: () => record("!")},
    {label: "Count", symbol: "plus", shortcut: "mod+k", onSelect: () => record("K")}
  ]},
  {label: "Hide window", shortcut: "mod+j", onSelect: () => {
    record("H");
    Window.get("main")?.hide();
  }}
]}]);
// Cold launch must survive a late subscription.
setTimeout(() => {
  Application.on("openFiles", ({paths}) => {
    console.log("M5 documents " + JSON.stringify(paths));
    files.update(old => old.concat(paths));
  });
  console.log("M5 listening");
}, 100);
mount(() => <View style={{padding: 28, gap: 12}}>
  <Text style={{fontSize: 22}}>NSH · 系统交互验收</Text>
  <Text accessibilityLabel={"files " + files().length}>文档 {files().length}</Text>
  <Text accessibilityLabel={"events " + (actions() || "idle")}>菜单与窗口 {actions()}</Text>
</View>);
