import { mount, Canvas, View, Text, signal, OffscreenCanvas } from "nsh";
import stripe from "./stripe@2x.png";
const uri = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAF0lEQVR4nGP4z8CAFWEXJU+CqoZhlwAA6TA/wcv07EsAAAAASUVORK5CYII=";
const status = signal("pending");
async function check() {
  const actual = new OffscreenCanvas(8,8), expected = new OffscreenCanvas(8,8);
  const a = actual.getContext("2d"), e = expected.getContext("2d");
  a.drawImage(stripe,0,0,8,4,0,0,8,4);
  a.drawImage(uri,0,4,8,4,0,4,8,4);
  e.fillStyle = "#ff0000";
  e.fillRect(0,0,8,4);
  e.fillStyle = "#0000ff";
  e.fillRect(0,4,8,4);
  const [x,y] = await Promise.all([actual,expected].map(async c => new Uint8Array(await (await c.convertToBlob()).arrayBuffer())));
  status.set(x.length === y.length && x.every((v,i)=>v === y[i]) ? "image passed" : "different PNG");
}
mount(()=><View style={{backgroundColor:"white"}}>
  <Canvas testID="chart" style={{width:120,height:40}} draw={c=>{
    c.drawImage(stripe,0,0);
    c.drawImage(stripe.url,5,0);
    c.drawImage(uri,10,0);
    c.drawImage(stripe,20,0,40,40);
    c.translate(60,0);
    c.drawImage(stripe,0,4,8,4,0,0,40,40);
    c.drawImage("asset:/missing.png",0,0);
    status.set("drawn");
  }}/>
  <Text>{status()}</Text>
  <View testID="export" onPress={check} style={{width:20,height:20}}/>
</View>);
