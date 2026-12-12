import { mount, signal, Text, View } from "nsh";

const changed = signal(false);
mount(() => <View style={{width:200}}>
  <View style={{padding:4, paddingTop:"calc(env(safe-area-inset-top) + 20px)",
    paddingLeft:"calc(1rem + env(safe-area-inset-left))", paddingRight:"env(unknown, 6pt)",
    paddingBottom:"env(keyboard-inset-height, 7px)"}}>
    <View testID="inline" style={{height:10}} />
  </View>
  <View class="pt-[calc(env(safe-area-inset-top)+8px)] pl-[calc(4px_+_env(safe-area-inset-left))]">
    <View testID="utility" style={{height:10}} />
  </View>
  <View style={{padding:5, paddingTop:"env(unknown)", paddingRight:Infinity, paddingLeft:NaN}}>
    <View testID="bad" style={{height:10, width:NaN, minHeight:Infinity}} />
  </View>
  <View testID="dynamic" style={{height:10, width:30,
    marginLeft:changed() ? "calc(env(safe-area-inset-left) + 12px)" : "env(unknown, 2px)"}} />
  <Text testID="change" onPress={() => changed.set(true)}>Change</Text>
</View>);
