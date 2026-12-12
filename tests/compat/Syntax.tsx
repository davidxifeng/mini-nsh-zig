import { type Signal, signal, type Style, mount, View as Box } from "nsh";
import * as UI from "nsh";
import type {
  ViewProps,
  TextProps,
} from "nsh";

const row = { flexDirection: "row", gap: 4 } as const satisfies Style;
const identity = <T,>(value: T): T => value;
type Format<T> = (item: T) => string;

function Value<T>(props: { item: T; format: Format<T> }): JSX.Element {
  return <UI.Text>{props.format(props.item)}</UI.Text>;
}

function App() {
  const count: Signal<number> = signal<number>(0);
  const format: (n: number) => string = (n: number) => n ? "updated" : "ready";
  const pair = identity({ first: 1, second: 2 });
  const pick = (flag: boolean, a: number, b: number): number => (flag ? a : b);
  const bump = () => count.set(pick(false, pair.first, pair.second));
  const props = { style: row } satisfies ViewProps;
  return (
    <Box style={props.style} onPress={bump}>
      <UI.Text>Update</UI.Text>
      <Value<number> item={count()} format={format} />
      <UI.Text>Count {count() as number}</UI.Text>
    </Box>
  );
}

mount(App);
