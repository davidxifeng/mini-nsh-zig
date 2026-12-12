import label, { type Item, type Step } from "./data";
import field, { initial, type Item as RecordItem } from "./data";
import { mount, signal, View, Text } from "nsh";

type Handler = (
  item: RecordItem,
  direction: Step,
) => void;

function valid(v: unknown): v is { score: number } {
  return typeof v === "object" && v !== null && "score" in v;
}
function register(handler: Handler): () => void {
  return () => handler(item, -1);
}

const dirs = [-1, 1] as const;
const direction = 1 as (typeof dirs)[number];
const item: Item = { type: "panel" as "panel" | "other", score: initial };
const score = signal(0);
const change = ({ score: value }: Item, step: -1 | 1) => score.set(value + step);
const apply = register(change);
const [inc]: [Step] = [direction];
if (!valid(item) || field !== label) throw Error("invalid item");
change(item, inc);
mount(() => <View
    // Property comments, as in the editor.
    testID="update"
    /* handler */
    onPress={apply}>
  <If when={item.type === "panel"}>
    <Text>{label} {score()}</Text>
  </If>
</View>);
