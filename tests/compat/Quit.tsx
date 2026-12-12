import { mount, signal, Text, View } from "nsh";
import { Application } from "nsh/desktop";

const log = signal("app");
const record = (event:string) => log.update(s => s+" "+event);
const delay = (ms:number) => new Promise<void>(resolve => setTimeout(resolve,ms));
Application.on("quit", async () => {
  record("start");
  await delay(120);
  record("slow");
});
Application.on("quit", () => { throw new Error("cleanup failed"); });
Application.on("quit", () => Promise.reject("rejected cleanup"));
Application.on("quit", async () => {
  record("next");
  await delay(40);
  record("fast");
});
const off = Application.on("quit", () => record("removed"));
off();

mount(() => <View>
  <Text>{log()}</Text>
  <Text onPress={() => { Application.quit(); Application.quit(); }}>Quit</Text>
  <Text onPress={() => {
    Application.on("quit", () => new Promise<void>(() => {}));
    Application.quit();
  }}>Timeout</Text>
</View>);
