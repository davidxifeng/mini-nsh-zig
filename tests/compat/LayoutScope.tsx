import { mount, signal, View, type ViewRef } from "nsh";
let region!: ViewRef;
const open = signal(false);
mount(()=><View style={{width:240}}>
  <View style={{flexDirection:"row",height:40}}>
    <View ref={region} style={{width:open()?120:40}}/>
    <View testID="rest" style={{flex:1}}>
      <View testID="content" style={{width:"100%",height:20}}/>
    </View>
  </View>
  <View style={{height:20}}>
    <View testID="independent" style={{width:open()?90:20,height:20}}/>
  </View>
  <View testID="move" style={{height:20}} onPress={()=>{
    region.animateLayout({type:"linear",duration:100});
    open.set(!open());
  }}/>
</View>);
