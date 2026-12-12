import { mount, View, Text, keymap, signal } from "nsh";
import { Dialog } from "nsh/base";

const hits = signal(0);
keymap.bind("escape", () => hits.update(n => n + 1));
mount(() => <View>
  <Text>Page {hits()}</Text>
  <Dialog backdropClass="bg-transparent" animation="none" backdropTestID="first" class="m-auto w-24 h-20">
    <Text>One</Text>
    <Dialog backdropClass="bg-transparent" animation="none" backdropTestID="second" class="m-auto w-24 h-20">
      <Text>Two</Text>
    </Dialog>
  </Dialog>
</View>);
