// Staged with the upstream font by compat.sh.
import { Text, View, mount, registerFont, signal, type ViewRef } from "nsh";
import url from "./face.woff2?url";

const status = signal("ready");
let label!: ViewRef;
const blocked = "https://fonts.invalid/face.ttf";
async function exercise() {
  try {
    const before = await label.measure();
    const response = await fetch(url);
    const bytes = new Uint8Array(await response.arrayBuffer());
    const stored = new Uint8Array(bytes.length+3);
    stored.set(bytes,2);
    const pending = registerFont(stored.subarray(2,2+bytes.length));
    stored.fill(0);
    const {family} = await pending;
    const after = await label.measure();
    if (!before || !after || before.bounds.size.width === after.bounds.size.width)
      throw Error("font did not reflow");
    if ((await registerFont(url)).family !== family) throw Error("repeated registration");
    try { await registerFont(blocked); }
    catch (error) {
      const e = error as Error & {code:string;permission:string;resource:string};
      if (e.code==="ERR_ACCESS_DENIED" && e.permission==="network" && e.resource===blocked) {
        status.set(family+" reflowed and denied");
        return;
      }
      throw error;
    }
    throw Error("unexpected grant");
  } catch (e) { console.error(String(e)); status.set("failed"); }
}
mount(() => <View style={{alignItems:"flex-start"}}>
  <Text style={{fontFamily:"Pacifico",fontSize:24}} ref={label}>Narrow iiiiiii</Text>
  <View testID="run" onPress={exercise}><Text>{status()}</Text></View>
  <View testID="pending" onPress={()=>{void registerFont(url);}}/>
</View>);
