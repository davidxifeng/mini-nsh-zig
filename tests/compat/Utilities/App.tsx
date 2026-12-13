import { mount, View, Text, setTheme, signal } from "nsh";
const active = signal(false);
mount(() => <View class="p-1 gap-2">
  <View testID="a" class="w-10 h-5 bg-brand rounded-card" onPress={() => {
    setTheme({cssVars:{theme:{border:"#000"}}});
    active.set(true);
  }} />
  <View testID="b" class="w-card h-[2rem] bg-blue-500"/>
  <View testID="c" class={active() ? "size-4 bg-brand-600" : "size-1 bg-brand"} />
  <Text testID="type" class="text-reading font-book">Theme<Text style={{fontFamily:"Menlo"}}>Nested</Text></Text>
  <View testID="effects" class={active() ? "h-1 shadow-none" : "h-1 inset-shadow-xs inset-ring-2 inset-ring-white ring-offset-1 ring-2 ring-[#101010] shadow-sm/20 shadow-[#ff0000]"} />
  <View testID="override" class="h-1 shadow-sm" style={{boxShadow:active()?"none":"1px 2px black"}}/>
</View>);
