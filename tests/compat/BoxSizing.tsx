import { mount, signal, Text, View, Input } from "nsh";

const wide = signal(false);
mount(() => <View style={{width:240,height:240}}>
  <View style={{width:wide()?200:160,height:100}}>
    <Text testID="line" class="px-2"
      style={{width:140,height:32,paddingLeft:"10%",paddingRight:0}}>Left</Text>
    <Input testID="field" style={{width:140,height:40,paddingHorizontal:"5%",borderLeftWidth:1}}/>
  </View>
  <View testID="box" class="box-content flex-col" style={{display:"flex",width:90,height:60,padding:5}}>
    <View class="aspect-video" style={{width:32}}/>
    <View testID="second" style={{width:10,height:10}}/>
  </View>
  <View testID="resize" onPress={() => wide.set(!wide())}/>
</View>);
