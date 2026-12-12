import { View, signal, mount, setTheme } from "nsh";

const dark = signal(false);
setTheme({cssVars:{theme:{veil:"hsla(0.5turn, 100%, 50%, 25%)"}}});
mount(() => <View>
  <View testID="shade" class="h-8" onPress={() => dark.set(true)}
    style={{backgroundColor: dark() ? "#f008" : "rgba(44,42,38,0.28)"}}/>
  <View testID="tint" class="h-8 bg-veil"/>
  <View testID="short" class="h-8 bg-[#abc]"/>
  <View testID="rgb" class="h-8 bg-[rgba(255,0,0,0.5)]"/>
</View>);
