import { mount, signal, Text, View } from "nsh";

const stage = signal(0);
const tapped = signal(0);
mount(() => <View style={{width:300,height:230}}>
  <View testID="panel" onPress={() => tapped.update(n=>n+1)}
    style={{
      width:stage() ? 220 : 180, height:120, borderRadius:stage() ? 16 : 10,
      backgroundColor:"#ff000044", borderColor:"white", borderWidth:1,
      backdropFilter:stage()<3 ? "blur(16px)" : "none",
      glassEffect:stage()===0 ? "regular" : stage()===1 ? "clear interactive" : "none",
      glassTintColor:stage()===0 ? "#ff008880" : null
    }}>
    <View testID="child" style={{width:80,height:36}} onPress={() => tapped.update(n=>n+10)}/>
  </View>
  <View testID="plain" style={{width:148,height:64,backgroundColor:"#0000ff40",
    backdropFilter:stage()===3 ? undefined : "blur(8px)", borderRadius:8}}/>
  <View testID="next" onPress={() => stage.set((stage()+1)%4)}/>
  <Text>Presses {tapped()}</Text>
</View>);
