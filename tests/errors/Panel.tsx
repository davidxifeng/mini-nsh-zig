import { Text, View } from "nsh";

interface Unused {
  value: number;
}

export function Panel() {
  return (
    <View>
      <View onPress={() => {
        throw new Error("Nested handler");
      }}>
        <Text>Throw</Text>
      </View>
    </View>
  );
}
