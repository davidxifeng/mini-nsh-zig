import { mount, signal, Text, View } from "nsh";

const mode = signal(0);
mount(() => <View>
  <View class="flex-row flex-wrap" style={{width:100, gap:4,
      flexWrap:mode() === 0 ? "wrap" : mode() === 1 ? "wrap-reverse" : "nowrap"}}>
    <View testID="first" style={{width:48,height:20,flexShrink:0}}/>
    <View testID="second" style={{width:48,height:20,flexShrink:0}}/>
    <View testID="third" style={{width:48,height:20,flexShrink:0}}/>
  </View>
  <View style={{flexDirection:"row-reverse",alignItems:"baseline",width:120}}>
    <View testID="short" style={{width:20,height:10}}/>
    <View testID="tall" style={{width:20,height:25}}/>
    <View testID="top" style={{width:20,height:10,alignSelf:"self-start"}}/>
  </View>
  <View class="flex-row flex-wrap-reverse w-20">
    <View testID="reverse" class="w-20 h-5"/>
    <View class="w-20 h-5"/>
  </View>
  <View testID="next" onPress={() => mode.set((mode()+1)%3)}><Text>Next</Text></View>
</View>);
