import { If, mount, signal, WebView, Text, View, type WebViewRef } from "nsh";

const status = signal("loading"), visible = signal(true);
let page!: WebViewRef;
Promise.all([WebView.available(),WebView.inputAvailable()]).then(values => status.set(values.join("/")));
mount(() => <View>
  <Text>{status()}</Text>
  <Text testID="send" onPress={() => {
    page.sendInput({type:"text",text:"offscreen"});
    page.sendInput({type:"click",x:10,y:10});
    page.sendInput({type:"key",key:"Tab"});
  }}>Send</Text>
  <Text testID="toggle" onPress={() => visible.set(!visible())}>Toggle</Text>
  <If when={visible()}><WebView ref={page} testID="page" html="<p>test</p>" style={{width:200,height:120}}/></If>
</View>);
