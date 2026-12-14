import { mount, signal, Text, View } from "nsh";
import { Application } from "nsh/desktop";

const result = signal("pending");
let stop = () => {};
function listen() {
  stop();
  stop = Application.on("openFiles", ({paths}) => {
    result.update(s => s + "/" + paths.length + ":" + paths[0] + ":" + paths[paths.length - 1]);
  });
}
mount(() => <View>
  <Text>{result()}</Text>
  <Text onPress={listen}>Listen</Text>
  <Text onPress={() => stop()}>Stop</Text>
</View>);
