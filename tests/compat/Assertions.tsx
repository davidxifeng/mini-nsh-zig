import { mount, Text, View, signal } from "nsh";

class Box { label!: string; }
let box!: Box;
box = new Box();
box.label = "ready";

const rows: (Box | null)[] = [box, null];
const read = (index: number): Box | null => rows[index];
const show = signal(false);
const toggle = () => show.set(!show());
if (!/ready!/.test(box.label + "!") || read(1) !== null || !read(0)) throw Error("negation");

mount(() => (
  <View onPress={toggle!} testID="assertions">
    <Text>{show() ? read(0)!.label! : rows[0]!.label.toUpperCase()}</Text>
  </View>
));
