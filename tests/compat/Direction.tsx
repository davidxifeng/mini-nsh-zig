import { mount, signal, View } from "nsh";

const rtl = signal(false);
mount(() => <View style={{width:220,height:120,direction:rtl()?"rtl":"ltr"}}>
  <View style={{width:200,height:30,flexDirection:"row"}}>
    <View testID="flow" style={{width:30,height:20,marginStart:10}}/>
    <View testID="edge" style={{position:"absolute",start:"5%",height:20,width:20}}/>
  </View>
  <View style={{width:200,height:30,direction:"ltr",paddingStart:4}}>
    <View testID="pinned" style={{width:30,height:20}}/>
  </View>
  <View testID="flip" onPress={() => rtl.set(!rtl())}/>
</View>);
