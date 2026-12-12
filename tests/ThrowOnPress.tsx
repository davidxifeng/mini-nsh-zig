import { mount, Text, View } from "nsh";

function fail() {
  throw new Error("Intentional UI test failure");
}

mount(() => (
  <View onPress={fail}>
    <Text>Try</Text>
  </View>
));
