import { mount, signal, Text, View } from "nsh";
import { DockArea, type DockAreaRef } from "nsh/base";

let ref!: DockAreaRef;
const status = signal("start"), removed = signal("");
function pane(id:string) {
  const count = signal(0);
  return <Text testID={"body-"+id} onPress={()=>count.update(v=>v+1)}>{id} clicks {count()}</Text>;
}
async function move() {
  const group = (await ref.groupOf("a"))!;
  ref.addPanel("b","left",140);
  ref.movePanel("c",{group,index:0,activate:false});
  const layout = await ref.layout();
  const tabs = layout.center.type === "split" ? layout.center.children[0] : layout.center;
  if (tabs.type === "tabs") status.set(tabs.panels.join("")+"/"+tabs.activeIndex+"/"+layout.left?.size);
}
async function split() {
  const group = (await ref.groupOf("a"))!;
  ref.movePanel("b",{group,side:"right",size:180});
  const layout = await ref.layout();
  if (layout.center.type === "split") status.set("split "+layout.center.sizes?.[1]+"/"+layout.left?.size);
}
async function merge() {
  ref.addPanel("b");
  ref.addPanel("a");
  const group = (await ref.groupOf("a"))!;
  ref.movePanel("b",{group,index:0,activate:false});
  const layout = await ref.layout();
  const tabs = layout.center.type === "split" ? layout.center.children[0] : layout.center;
  if (tabs.type === "tabs") status.set(tabs.panels.join("")+"/"+tabs.activeIndex);
}
async function insert() {
  const group = (await ref.groupOf("a"))!;
  ref.movePanel("d",{group,side:"left",size:120});
  ref.movePanel("e",{group,side:"left",size:130});
  const row = (await ref.layout()).center;
  if (row.type === "split") status.set("row "+row.children.length+"/"+row.sizes?.slice(0,2).join(","));
}
mount(()=><View>
  <DockArea style={{width:720,height:200}} ref={v=>{if(v) ref=v;}} compact={false} locked
    defaultLayout={{center:{type:"tabs",panels:["a","b"]}}}
    tabBarClass="h-[24px]" renderPanel={({id})=>pane(id)} onPanelRemove={({panel})=>removed.set(panel)}/>
  <Text>{status()} removed=[{removed()}]</Text>
  <Text onPress={move}>Move</Text>
  <Text onPress={split}>Split</Text>
  <Text onPress={merge}>Merge</Text>
  <Text onPress={insert}>Insert</Text>
</View>);
