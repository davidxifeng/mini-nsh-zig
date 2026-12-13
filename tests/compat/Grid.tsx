import { mount, signal, View } from "nsh";

const inset = signal(false);
mount(() => <View style={{width:260,height:200}}>
  <View style={{display:"grid",width:260,height:60,
    gridTemplateColumns:inset()?"[a] 60px [b] 1fr [c] 20px":"[a] 40px [b] 1fr [c] 20px", gridAutoRows:"30px"}}>
    <View testID="span" style={{gridColumn:"b / c"}}/>
    <View testID="wide" style={{gridColumn:"a / -1"}}/>
  </View>
  <View style={{display:"grid",width:240,height:40,gridTemplateColumns:"repeat(3, [col] minmax(0, 1fr))"}}>
    <View testID="middle" style={{gridColumn:"col 2",gridRow:1}}/>
  </View>
  <View testID="toggle" onPress={() => inset.set(!inset())}/>
</View>);
