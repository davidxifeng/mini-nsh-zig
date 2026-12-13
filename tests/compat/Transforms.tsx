import { View, Text, createAnimatedValue, mount, signal } from "nsh";

const grow = signal(false);
const delta = createAnimatedValue(3);
mount(() => <View>
  <View testID="fixed" style={{width:80,height:24,transformOrigin:"top left",
    transform:"translateX(5px) scale(2)",backfaceVisibility:"hidden"}}/>
  <View testID="mixed" style={{width:grow()?120:40,height:40,
    transformOrigin:[0,"0%"], translate:["50%",1], scale:2, transform:[{translateX:delta},{translateY:4}]}}/>
  <Text testID="move" onPress={()=>delta.set(10)}>Move</Text>
  <Text testID="resize" onPress={()=>grow.set(true)}>Resize</Text>
</View>);
