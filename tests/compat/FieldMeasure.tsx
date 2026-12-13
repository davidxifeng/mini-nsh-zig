import { View, mount } from "nsh";
import { Input } from "nsh/base";

mount(() => <View style={{flexDirection:"row",alignItems:"flex-start"}}>
  <Input testID="plain" placeholder="A placeholder much longer than the average field" />
  <Input testID="large" style={{fontSize:20}} />
  <Input testID="fixed" style={{width:40}} />
</View>);
