import { cleanup, mount, signal, Text, View } from "nsh";
import { Combobox, type ComboboxRef } from "nsh/base";

const rows = Array.from({length:10000},(_,i)=>({value:String(i),title:"Item "+i,disabled:i===1}));
const shown=signal(true), report=signal(""), confirmed=signal(""), commits=signal(0);
let api:ComboboxRef, live=0, peak=0, draws=0;
function inspect() {
  report.set([live===0?"idle":"mounted", peak<=15, draws<=60].join("/"));
}
mount(()=><View>
  <If when={shown()}>
    <Combobox ref={r=>{if(r)api=r;}} items={rows} inputTestID="box" accessibilityLabel="Catalog"
      itemStyle={{height:32}} listStyle={{height:128}} inputStyle={{width:200,height:32}}
      renderItem={row=>{
        draws++;
        peak=Math.max(peak,++live);
        cleanup(()=>{live--;});
        return <Text>{row.title}</Text>;
      }}
      onConfirm={({value})=>{confirmed.set(value.join(","));commits.update(n=>n+1);}}
      triggerButton={<View testID="toggle" style={{height:32,width:32}}/>}/>
  </If>
  <Text>{`Confirmed ${confirmed()} (${commits()})`}</Text>
  <Text testID="focus" onPress={()=>api.focus()}>Focus</Text>
  <Text testID="check" onPress={inspect}>Check</Text>
  <Text testID="remove" onPress={()=>shown.set(false)}>Remove</Text>
  <Text>{report()}</Text>
</View>);
