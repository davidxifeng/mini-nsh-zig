import {mount, Text, View, signal} from "nsh";

const alt = signal("$x²$");
mount(() => <View>
  <Text testID="formula" style={{userSelect:"text"}}>
    🌸 <View copyText={alt()} style={{width:18,height:12}} />+<View style={{width:4,height:6}} /> end
  </Text>
  <Text onPress={()=>alt.set("🍎")}>Change</Text>
  <Text onPress={()=>alt.set("")}>Remove</Text>
</View>);
