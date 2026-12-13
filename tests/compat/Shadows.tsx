import { mount, signal, Text, View } from "nsh";

const phase = signal(0);
const layers = "4px 6px 12px 3px rgba(255,0,0,0.5), 0 0 0 1px #0001, inset 0 4px 8px -1px #1234";
mount(() => <View style={{padding:24, gap:30, backgroundColor:"white"}}>
  <View testID="card" style={{width:phase() === 1 ? 120 : 100, height:60,
    borderRadius:10, overflow:"hidden", backgroundColor:phase() === 0 ? "white" : "#ffffff80",
    boxShadow:phase() === 2 ? "none" : layers}}>
    <View style={{width:200,height:12,backgroundColor:"blue"}}/>
  </View>
  <View testID="array" style={{width:100,height:40,color:phase() === 1 ? "#f00" : "#0f0",
    boxShadow:phase() === 2 ? undefined : [{x:-2, y:3, spread:-1}, {x:0,y:0,blur:10,color:0x123456,inset:true}]}}/>
  <View style={{height:50}}>
    <View testID="static" style={{width:90,height:40,boxShadow:"0 0 0 1px rgba(0,0,0,0.05), 0 2px 2px rgba(0,0,0,0.05), 0 4px 8px rgba(0,0,0,0.025)"}}/>
  </View>
  <Text testID="plain" style={{textShadow:phase() === 1 ? "none" : "1px 2px 4px red, 0 2px 4px #1234"}}>Shadow</Text>
  <Text testID="runs" class={phase() === 1 ? "text-shadow-none" : "text-shadow-lg"}>Inline <Text style={{fontSize:12}}>runs</Text></Text>
  <View testID="next" onPress={() => phase.set((phase()+1)%3)}/>
</View>);
