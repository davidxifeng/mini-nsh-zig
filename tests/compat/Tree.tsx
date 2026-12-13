import {cleanup, mount, signal, Text, View} from "nsh";
import {Tree, type TreeRef, type TreeItem} from "nsh/base";

const files:TreeItem[]=Array.from({length:10000},(_,i)=>({id:"f"+i,label:"File"+i,disabled:i===1}));
const root:TreeItem={id:"root",label:"Root",children:[
  {id:"dir",label:"Directory",children:files},
  {id:"second",label:"Second"}
]};
const visible=signal(true), selected=signal("-"), report=signal(""), events=signal("");
let api:TreeRef, renders=0, live=0, peak=0, mark=0;
function inspect() { report.set([live>0,peak<=22,renders===mark].join("/"));mark=renders; }
mount(()=><View>
  <If when={visible()}>
    <Tree ref={r=>{if(r)api=r;}} testID="tree" items={[root]} style={{height:100}} itemStyle={{height:20}}
      onExpand={({id})=>events.set(events()+"+"+id)}
      onCollapse={({id})=>events.set(events()+"-"+id)}
      onExpandedChange={({expanded})=>events.set(events()+"["+expanded.length+"]")}
      onSelectedChange={({selected:id})=>selected.set(id)}
      onAction={({id})=>events.set(events()+"!"+id)}
      renderItem={n=>{
        renders++;
        peak=Math.max(peak,++live);
        cleanup(()=>{live--;});
        return <Text>{n.label}</Text>;
      }}/>
  </If>
  <Text testID="reveal" onPress={()=>api.revealItem("f9999")}>Reveal</Text>
  <Text testID="focus" onPress={()=>api.focus()}>Focus</Text>
  <Text testID="inspect" onPress={inspect}>Inspect</Text>
  <Text testID="remove" onPress={()=>visible.set(false)}>Remove</Text>
  <Text>{selected()}</Text>
  <Text>{events()}</Text>
  <Text>{report()}</Text>
</View>);
