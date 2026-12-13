import { inputModality, mount, signal, Input, Text, View } from "nsh";

const seen = signal("none");
const record = () => seen.set(inputModality() ?? "unknown");
mount(() => <View>
  <Text>{"Last " + (inputModality() ?? "none")}</Text>
  <Text>{"Handler " + seen()}</Text>
  <View testID="button" focusable onPress={record} style={{width:100,height:32}}
    class="hover:bg-blue-500 opacity-50 focus:opacity-75 focus-visible:opacity-100" />
  <Input testID="entry" style={{height:32,opacity:0.5}} focusVisibleStyle={{opacity:1}} />
  <Text testID="pointer" onPress={record}>Pick</Text>
</View>);
