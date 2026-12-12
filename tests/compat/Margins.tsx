import { View, signal, mount } from "nsh";

const released = signal(false);
mount(() => <View style={{width:800,height:600}}>
  <View class="w-full h-[200px]">
    <View class="m-auto max-w-full w-[400px] h-20" testID="sakura"
      onPress={() => released.set(true)} style={released() ? {marginLeft:0} : {}}/>
  </View>
  <View class="w-full h-[200px]">
    <View testID="mymd" style={{width:420,height:100,margin:"auto",alignSelf:"center"}}/>
  </View>
  <View class="w-full h-[200px]">
    <View testID="side" class="mx-auto ml-4 h-10 w-20"/>
    <View testID="end" class="self-end h-10 w-20" style={{marginRight:"10%"}}/>
    <View testID="reset" class="self-end h-10 w-20" style={{alignSelf:released() ? "auto" : "center"}}/>
    <View testID="last" class="h-10 w-20" style={{marginHorizontal:"auto",marginTop:"auto"}}/>
  </View>
</View>);
