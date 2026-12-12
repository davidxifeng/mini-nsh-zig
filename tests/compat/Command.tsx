import { View, Text, signal, mount } from "nsh";
import { Command, type CommandRef } from "nsh/base";
let api!: CommandRef;
const items = Array.from({length:10000},(_,i)=>({
  id:String(i),label:"Item "+i,disabled:i===1,keywords:i===87?["日本語","Tokyo"]:[],
}));
const status = signal(""), lit = signal(""), stats = signal("");
let drawn = 0;
mount(() => <View>
  <Command ref={api} searchTestID="search" items={items} style={{height:230,width:240}}
    searchStyle={{height:30,width:240}} listStyle={{height:200}} itemStyle={{height:32}}
    renderItem={entry => { drawn++; return <Text>{entry.label}</Text>; }}
    onSelect={({id})=>status.set("chosen "+id)}
    onHighlightChange={({highlighted})=>lit.set("lit "+highlighted)}
    empty={<Text>No results</Text>} onCancel={()=>status.set("cancelled")}/>
  <View testID="inspect" onPress={async () => stats.set([await api.matchedCount(),drawn<60].join("/"))}/>
  <View testID="jump" onPress={()=>api.highlight("8000")}/>
  <Text>{lit()}</Text><Text>{status()}</Text><Text>{stats()}</Text>
</View>);
