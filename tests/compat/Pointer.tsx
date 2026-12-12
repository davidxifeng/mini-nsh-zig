import { mount, signal, View } from "nsh";

const enabled = signal(false);
mount(() => <View style={{width:200, height:120}}>
  <View testID="stage" class="absolute inset-0" onPress={() => enabled.set(!enabled())}/>
  <View class="absolute inset-0" style={{pointerEvents:enabled() ? "auto" : "none"}}>
    <View testID="overlay" class="absolute inset-0"/>
    <View testID="badge" class="absolute top-0 left-0 size-8 pointer-events-auto"/>
  </View>
  <View class="absolute top-0 right-0 size-12" style={{pointerEvents:"box-none"}}>
    <View testID="corner" class="absolute top-0 right-0 size-4"/>
  </View>
  <View testID="group" class="absolute bottom-0 right-0 size-8" style={{pointerEvents:"box-only"}}>
    <View class="absolute inset-0"/>
  </View>
</View>);
