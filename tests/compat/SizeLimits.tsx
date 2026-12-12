import { View, signal, mount } from "nsh";
const release = signal(false);
mount(() => <View style={{width:800,height:400}}>
  <View testID="min" style={{width:20,height:10,minWidth:"20%",minHeight:40}}/>
  <View testID="max" style={{width:500,height:80,maxWidth:200,maxHeight:"15%"}}/>
  <View testID="percent" class="w-full max-w-[78%] min-h-8"/>
  <View testID="named" class="w-full max-w-md h-12 max-h-8"/>
  <View testID="toggle" class="w-full max-w-3xl min-h-8" onPress={() => release.set(true)}
    style={release() ? {maxWidth:"auto",minHeight:"auto",height:10} : {maxWidth:"80%"}}/>
  <View testID="restore" class="w-24 h-8"
    style={release() ? {} : {display:"none",width:60,maxWidth:20}}/>
</View>);
