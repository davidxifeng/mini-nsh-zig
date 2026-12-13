import { OffscreenCanvas, View, Text, Image, mount, signal, cleanup } from "nsh";
const size = signal("waiting");
const source = signal<string|undefined>(undefined);
const canvas = new OffscreenCanvas(12.9,10);
const ctx = canvas.getContext("2d");
if (!(canvas instanceof OffscreenCanvas) || canvas.width!==12 || canvas.getContext("webgl")!==null ||
    ctx!==canvas.getContext("2d")) throw Error("context");
async function exportImage() {
  ctx.fillStyle="#ff0000";
  ctx.fillRect(0,0,12,5);
  ctx.fillStyle="#0000ff";
  ctx.fillRect(0,5,12,5);
  const image = canvas.convertToBlob({type:"image/gif",scale:2.5});
  ctx.fillStyle="#00ff00";
  ctx.fillRect(0,0,12,10);
  const pending = Array.from({length:15},()=>canvas.convertToBlob());
  const code = (e:{code?:string})=>e.code;
  const extra = canvas.convertToBlob().catch(code);
  const oversized = new OffscreenCanvas(8193,8193).convertToBlob().catch(code);
  const empty = new OffscreenCanvas(0,10).convertToBlob().catch(e=>e instanceof RangeError);
  const quota="ERR_NSH_QUOTA_EXCEEDED";
  if (await extra!==quota || await oversized!==quota || await empty!==true) throw Error("limits");
  const file=await image;
  if (file.type!=="image/png" || file.size===0) throw Error("PNG");
  await Promise.all(pending);
  const url=URL.createObjectURL(file);
  const {width,height}=await Image.getSize(url);
  source.set(url);
  size.set("PNG "+width+"x"+height);
}
mount(()=> <View>
  <Image src={source()} style={{width:120,height:100}} fit="fill"/>
  <Text>{size()}</Text>
  <View testID="render" onPress={()=>exportImage()}/>
  <View testID="queue" onPress={()=>{for (let i=0;i<10;i++) canvas.convertToBlob()}}/>
</View>);
cleanup(()=>{const url=source();if(url)URL.revokeObjectURL(url)});
