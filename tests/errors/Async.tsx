import { mount, Text, View } from "nsh";

async function fail() {
  await Promise.resolve();
  throw new Error("Rejected press");
}

mount(() => <View onPress={fail}><Text>Reject</Text></View>);
