import { mount, Text, View, signal } from "nsh";
const n = signal(0);
mount(() => <View testID="next" onPress={() => n.set(n()+1)}>
  <Text>{() => "value " + n()}</Text>
  <Text>read {( ) => n()} and {() => n()+1}</Text>
</View>);
