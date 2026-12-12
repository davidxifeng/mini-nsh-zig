import { mount, signal, View } from "nsh";
const wide = signal(false);
mount(() => <View style={{width: wide() ? 240 : 200, height: 120}} testID="stage" onPress={() => wide.set(true)}>
  <View class="flex-1" testID="flow"/>
  <View class="absolute inset-0" testID="particles">
    <View class="absolute top-3 right-2 size-4" testID="badge"/>
    <View testID="cover" style={{position: "absolute", inset: 4, left: "25%"}}/>
  </View>
  <View class="absolute inset-x-2 bottom-1 h-4" testID="subtitle"/>
  <View class="h-5" testID="footer"/>
</View>);
