import { If, mount, signal, WebView, Text, View, type WebViewRef } from "nsh";

const status = signal("loading"), visible = signal(true);
let page!: WebViewRef;
let removed: WebViewRef | undefined;
const answer = signal("waiting");
async function validate() {
  const failures: string[] = [];
  const web = removed ?? page;
  if (removed) removed.postMessage("after unmount");
  for (const query of [() => web.evaluate("1", {timeout:0}), () => web.evaluate("1", {timeout:NaN}),
                       () => web.evaluate("1", {timeout:"1" as unknown as number}), () => web.evaluate("1")]) {
    await query().catch((error) => failures.push(error.code ?? error.name));
  }
  const invalid: Record<string,string>[] = [{"bad name":"value"}, {"Token":"value\x00n"}, {"Token":"value\n"}];
  for (const headers of invalid) {
    try { web.load({src:"https://example.com", headers}); }
    catch (error) { failures.push((error as Error).name); }
  }
  answer.set(failures.join("/"));
}
Promise.all([WebView.available(),WebView.inputAvailable()]).then(values => status.set(values.join("/")));
mount(() => <View>
  <Text>{status()}</Text>
  <Text testID="send" onPress={() => {
    page.postMessage("quoted ' \" \n \\ \u2028 </script>");
    page.sendInput({type:"text",text:"offscreen"});
    page.sendInput({type:"click",x:10,y:10});
    page.sendInput({type:"key",key:"Tab"});
    answer.set("sent");
  }}>Send</Text>
  <Text>{answer()}</Text>
  <Text testID="verify" onPress={() => void validate()}>Verify</Text>
  <Text testID="toggle" onPress={() => { if (visible()) removed = page; visible.set(!visible()); }}>Toggle</Text>
  <If when={visible()}><WebView ref={page} testID="page" allowOrigin="https://pages.example.com/" html="<p>test</p>" style={{width:200,height:120}}/></If>
</View>);
