import {host, Image, mount, signal, Text, View} from "nsh";

const base = String(host.params.base);
const visible = signal(true), src = signal(base+"/api/superseded");
const next = base+"/api/image";
const events = signal(""), state = signal("starting"), shared = signal("waiting");
const log = (s:string) => events.set(events.peek()+s);
function replace() {
  visible.set(false);
  src.set(next);
}
mount(() => <View>
  <Text>{state()}</Text>
  <Text>{events()}</Text>
  <Text>{shared()}</Text>
  <If when={visible()}>
    <Image src={base+"/api/stalled"} onLoad={() => log("stale load")} onError={() => log("stale error")}/>
  </If>
  <Image src={src()} testID="primary" style={{width:32,height:16}} onLoadStart={() => log("[")}
    onLoad={e => log(String(e.size.width))} onLoadEnd={() => log("]")} onError={() => log("failed")}/>
  <Image src={visible()?undefined:next} testID="copy" style={{width:32,height:16}}
    onProgress={e => { if (e.loaded > 0 && e.loaded === e.total) log("+"); }}
    onLoad={e => shared.set("copy "+e.size.height)}/>
  <Text testID="switch" onPress={replace}>Replace</Text>
</View>);

// Wait until both reads have reached the server before replacing either.
fetch(base+"/api/started").then(r => r.text()).then(message => state.set(message));
