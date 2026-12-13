import { Application, pickSavePath } from "nsh/desktop";
import { Picker, Clipboard, createText, insert, openUrl } from "nsh";
async function denied(task: Promise<unknown>, permission: string) {
  try { await task; } catch (e: any) {
    if (e.permission === permission && e.code === "ERR_ACCESS_DENIED") return;
  }
  throw Error("unexpected permission for " + permission);
}
Promise.all([
  denied(Application.setLaunchAtLogin(true), "application"),
  Application.launchAtLogin().then(enabled => { if (enabled) throw Error("login status disclosed"); }),
  denied(pickSavePath(), "picker"),
  denied(Picker.pickFiles(), "picker"), denied(Picker.pickImages(), "picker"),
  denied(Clipboard.readText(), "clipboard"), denied(Clipboard.writeText("blocked"), "clipboard"),
  denied(Clipboard.writeImage("not an image"), "clipboard"),
  denied(Clipboard.hasImage(), "clipboard"), denied(Clipboard.readImage(), "clipboard"),
  denied(Clipboard.hasText(), "clipboard"), denied(Clipboard.readFiles(), "clipboard"),
  denied(openUrl("https://example.invalid"), "openUrl"),
]).then(() => insert(1, createText("permissions passed")));
