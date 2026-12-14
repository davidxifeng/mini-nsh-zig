import { keymap, mount, signal, Storage, Text, View } from "nsh";
import { Button, Input } from "nsh/base";
import { Window, currentWindow } from "nsh/desktop";

// Only the submission count survives a relaunch. Each window owns its draft.
const saved = signal(-1);
const saveError = signal(false);
Storage.getItem("submits").then(n => saved.set(Number(n || 0)), () => saveError.set(true));

function openPanel() {
  const existing = Window.get("panel");
  if (existing) existing.focus();
  else Window.open(Page, { id: "panel", kind: "panel", title: "NSH · 辅助窗口",
    defaultSize: {width: 500, height: 400} });
}

function Page() {
  const win = currentWindow();
  const main = win.id === "main";
  const title = main ? "主窗口" : "辅助窗口";
  const focused = signal(false);
  const composing = signal(false);
  const shortcuts = signal(0);
  const local = signal(0);
  keymap.bind("mod+k", () => shortcuts.update(n => n + 1), {scope: "window"});
  if (main) keymap.bind("mod+shift+p", openPanel, {scope: "window"});
  function submit() {
    if (saved() < 0) return;
    local.update(n => n + 1);
    saved.update(n => n + 1);
    Storage.setItem("submits", String(saved())).catch(() => saveError.set(true));
  }
  return <View testID={win.id} style={{flex: 1, backgroundColor: "#f4f6fa", padding: 28, gap: 16}}>
    <Text style={{fontSize: 12, color: "#3453a4", fontWeight: "bold"}}>NSH   /   macOS     ·     {title}</Text>
    <Text style={{fontSize: 23, fontWeight: "bold", color: "#17233f"}}>输入与焦点</Text>
    <Text style={{fontSize: 14, color: "#374969"}}>用输入法选词后按回车提交。⌘K 只应更新当前窗口。</Text>
    <Input testID={win.id + "-input"} accessibilityLabel={title + "输入框"} placeholder="试试输入「桜」或「你好」"
      submitBehavior="submit" onFocus={() => focused.set(true)} onBlur={() => focused.set(false)}
      onCompositionChange={e => composing.set(e.composing)} onSubmit={submit}
      style={{height: 44, paddingHorizontal: 12, backgroundColor: "#ffffff", borderWidth: 1,
        borderRadius: 8, borderColor: focused() ? "#264baf" : "#cad2df", color: "#152746", fontSize: 17}}/>
    <Text style={{fontSize: 14, color: "#284985"}}>{title} · {composing() ? "组合中" : focused() ? "已聚焦" : "未聚焦"}</Text>
    <Text style={{fontSize: 14, color: "#17233f"}}>{title}提交 {local()} 次 · 快捷键 {shortcuts()} 次</Text>
    <Text style={{fontSize: 14, color: "#374969"}}>{saveError() ? "存储失败" : saved() < 0 ? "读取中…" : "累计提交 " + saved() + " 次，仅保存次数"}</Text>
    <Button testID={win.id + "-action"} onPress={main ? openPanel : () => win.close()}
      style={{height: 40, alignItems: "center", justifyContent: "center", borderRadius: 8, backgroundColor: "#264baf"}}>
      <Text style={{fontSize: 15, color: "#ffffff"}}>{main ? "打开辅助窗口   ⇧⌘P" : "关闭辅助窗口"}</Text>
    </Button>
  </View>;
}
mount(() => <Window id="main" title="NSH · 交互验收" defaultSize={{width: 520, height: 418}}><Page/></Window>);
