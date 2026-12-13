import { If, List, mount, signal, Text, View, type TextSelectionEvent, type ViewRef } from "nsh";

const report = signal("idle"), show = signal(true);
let card: ViewRef;
const rows = [{id:10,s:"A🌸"},{id:11,s:"beta"}];
let drag = false, changes = 0;
function changed(e: TextSelectionEvent) {
  changes++;
  if (!e.text) { report.set("empty "+changes); return }
  if (e.dragging) { drag=true; return }
  const pos = (p?:typeof e.anchor) => p ? p.key+"@"+p.offset : "-";
  const geometry = e.bounds && e.bounds.size.width>0 && e.pageBounds &&
    Math.abs(e.pageBounds.origin.y - e.bounds.origin.y - 20) < 0.1;
  report.set([changes,e.text.replace(/\s+/g,"/"),e.start,pos(e.anchor),pos(e.focus),!!geometry,drag].join(" "));
  drag=false;
}
mount(()=><View style={{paddingTop:20}}>
  <If when={show()}><View selectable ref={r=>{if(r) card=r}} testID="card" onSelectionChange={changed}>
    <List each={rows} keyExtractor={row=>"row"+row.id} style={{height:48}} itemHeight={24}>
      {item=><Text style={{height:24}}>{item().s}</Text>}
    </List>
  </View></If>
  <Text>{report()}</Text>
  <View testID="clear" onPress={()=>card.clearSelection()}/>
  <View testID="toggle" onPress={()=>show.set(!show())}/>
</View>);
