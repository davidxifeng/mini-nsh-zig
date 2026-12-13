import { Scroll, View, createAnimatedValue, mount, signal } from "nsh";

const enabled = signal(true), bar = createAnimatedValue(10);
mount(() => <View style={{width:300,height:320}}>
  <Scroll testID="page" style={{height:120}}>
    <View style={{height:50}}/>
    <View style={{height:150}}>
      <View testID="heading" style={enabled()?{position:"sticky",top:bar,height:30}:{height:30}} onPress={()=>bar.set(36)}/>
      <View testID="body" style={{height:120}} onPress={()=>{}}/>
    </View>
    <View testID="tail" style={{height:500}} onPress={()=>{}}/>
  </Scroll>
  <Scroll testID="bottom" style={{height:120}}>
    <View testID="before" style={{height:200}} onPress={()=>{}}/>
    <View testID="footer" class="sticky" style={{height:20,bottom:"10%"}} onPress={()=>{}}/>
    <View style={{height:200}}/>
  </Scroll>
  <View testID="off" onPress={()=>enabled.set(false)}/>
</View>);
