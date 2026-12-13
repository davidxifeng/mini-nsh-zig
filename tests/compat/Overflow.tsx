import { mount, Scroll, signal, Text, View } from "nsh";

const clip = signal(true);
mount(() => <View>
  <View testID="box" class="overflow-hidden" style={{width:80,height:30,overflow:clip() ? "hidden" : "visible"}}>
    <View testID="child" style={{width:120,height:40,flexShrink:0}}/>
  </View>
  <View testID="rounded" class="rounded-lg overflow-visible" style={{width:80,height:30}}/>
  <View testID="static" style={{width:80,height:30,overflow:"hidden"}}/>
  <View testID="utility" class="w-20 h-5" classList={{"overflow-hidden":clip()}}/>
  <Scroll testID="viewport" style={{width:80,height:30,overflow:"visible"}}><Text>Scroll</Text></Scroll>
  <View testID="hidden" class={clip()?"invisible h-3":"visible h-3"}/>
  <View testID="cursor" style={{cursor:clip()?"none":"crosshair",height:8}}/>
  <View testID="toggle" onPress={() => clip.set(!clip())}><Text>Toggle</Text></View>
</View>);
