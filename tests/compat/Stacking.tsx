import { mount, signal, Text, View } from "nsh";

const level = signal(0), status = signal("ready");
mount(() => <View>
  <View style={{height:80}}>
    <View testID="a" class="z-10" focusable onFocus={() => status.set("focused")} onBlur={() => status.set("blurred")}
      style={{position:"absolute",width:100,height:70,zIndex:level()}}
      onPress={() => status.set("a")}/>
    <View testID="b" style={{position:"absolute",width:100,height:70}} onPress={() => status.set("b")}/>
    <View testID="low" class="-z-10" style={{position:"absolute",width:100,height:70}}/>
  </View>
  <View style={{height:80}}>
    <View testID="top" class="z-[12]" style={{position:"absolute",width:100,height:70}}/>
    <View testID="bottom" style={{position:"absolute",width:100,height:70,zIndex:4}}/>
  </View>
  <View testID="raise" onPress={() => level.set(1)}/>
  <View testID="reset" onPress={() => level.set(0)}/>
  <View testID="lower" onPress={() => level.set(-2)}/>
  <Text>{status()}</Text>
</View>);
