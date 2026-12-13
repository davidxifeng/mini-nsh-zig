import { mount, signal, Text, View } from "nsh";
import { Link } from "nsh/base";

const events = signal(""), disabled = signal(false);
mount(() => <View>
  <Link testID="go" current title="More" href="/route" openWith="app" disabled={disabled()}
    onOpen={({href}) => events.update(s => s + href)}
    onPress={() => events.update(s => s + "!")}>
    <Text>Next</Text>
  </Link>
  <Text testID="disable" onPress={() => disabled.set(true)}>Disable</Text>
  <Text>{events()}</Text>
</View>);
