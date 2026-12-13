import { mount, View, signal, type MacOsBackdrop } from "nsh";

const spec = signal<MacOsBackdrop | undefined>({});
const width = signal(80);
mount(() => <View>
  <View testID="surface" macos={{backdrop:spec()}} style={{
    width:width(), height:24, glassEffect:"regular", mixBlendMode:spec() ? "color" : "normal"
  }}/>
  <View testID="restyle" onPress={() => width.set(120)}/>
  <View testID="change" onPress={() => spec.set({material:"sidebar", blending:"behindWindow", state:"inactive"})}/>
  <View testID="clear" onPress={() => spec.set(undefined)}/>
  <View testID="reset" onPress={() => spec.set({})}/>
</View>);
