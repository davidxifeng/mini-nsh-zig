import { mount, signal, Text, View } from "nsh";

const step = signal(0);
const played = () => step() === 0 ? "声🌸" : step() === 1 ? "声🌸桜" : "声🌸桜音";
const unplayed = () => "声🌸桜音".slice(played().length);
mount(() => <View>
  <Text testID="caption" style={{fontSize:18, color:"#ff0000", textAlign:"center"}}><Text testID="played">{played()}</Text><Text class="text-[#00ff00]">{unplayed()}</Text></Text>
  <Text testID="conditional" class="font-bold">{played()}{unplayed() ? <Text class="font-normal text-[#00ff00]">{unplayed()}</Text> : null}</Text>
  <Text testID="note" class="font-bold text-[18px]">{step()}{" "}<Text class="font-normal text-[#00ff00]">（<Text style={{fontSize:14,letterSpacing:1,fontStyle:"italic"}}>読む</Text>）</Text>!</Text>
  <View testID="next" onPress={() => step.set((step()+1)%3)}><Text>Next</Text></View>
</View>);
