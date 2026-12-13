import { mount, signal, Text, View } from "nsh";
const reset = signal(false);
mount(()=><View>
  <Text testID="test" class="underline decoration-wavy decoration-red-500 decoration-2 underline-offset-4"
    style={{textDecorationLine:reset()?"none":"underline line-through"}}>Both</Text>
  <Text testID="runs" style={{textDecorationColor:"blue"}}>
    <Text class="underline decoration-dashed">dash</Text>
    <Text style={{textDecorationLine:"underline line-through",textDecorationStyle:"wavy",
      textDecorationThickness:1.5,textUnderlineOffset:reset()?1:2}}>stroke</Text>
  </Text>
  <View testID="reset" onPress={()=>reset.set(true)}/>
</View>);
