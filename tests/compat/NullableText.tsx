import { mount, signal, Text, View } from "nsh";

const message = signal<string | null | undefined>(null);
mount(() => <View>
  <Text>{message()}</Text>
  <Text>{() => message()}</Text>
  <Text>[{message()}]{() => undefined}{0}</Text>
  <View testID="fail" onPress={() => message.set("読み込み失敗")} />
  <View testID="clear" onPress={() => message.set(undefined)} />
</View>);
