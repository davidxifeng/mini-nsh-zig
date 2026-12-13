import { mount, signal, Text, View } from "nsh";
const active = signal(true);
mount(()=><View>
  <Text testID="line" style={{fontSize:14}}>A<Text class="align-super" style={{fontSize:10}}>B<Text style={{verticalAlign:active()?"-25%":"baseline",lineHeight:20}}>C</Text></Text><Text class="align-[-2px]">D</Text><Text style={{verticalAlign:"sub"}}>E</Text></Text>
  <View testID="reset" onPress={()=>active.set(false)} />
</View>);
