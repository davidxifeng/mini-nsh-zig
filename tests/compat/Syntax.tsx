import { type Signal, signal, type Style, mount, View as Box } from "nsh";
import * as ui from "nsh";
import type {
  ViewProps,
  TextProps,
} from "nsh";

const row = { flexDirection: "row", gap: 4 } as const satisfies Style;
const identity = <T,>(value: T): T => value;
type Format<T> = (item: T) => string;

function Value<T>(props: { item: T; format: Format<T> }): JSX.Element {
  return <ui.Text>{props.format(props.item)}</ui.Text>;
}

const Note = () => <ui.Text style={{ fontSize: 14, color: "#444444" }}>(draft)</ui.Text>;

function App() {
  const count: Signal<number> = signal<number>(0);
  const format: (n: number) => string = (n: number) => n ? "updated" : "ready";
  const pair = identity({ first: 1, second: 2 });
  const pick = (flag: boolean, a: number, b: number): number => (flag ? a : b);
  const flag = true satisfies typeof pair extends { first: number }
    ? typeof pair extends { second: number } ? boolean : never
    : never;
  const bump = () => count.set(pick(flag as boolean ? false : true, pair.first, pair.second));
  const props = { style: row } satisfies ViewProps;
  return (
    <Box style={props.style} onPress={bump}>
      <Note />
      <ui.Text>Update</ui.Text>
      <Value<number> item={count()} format={format} />
      <ui.Text>Count {count() as number}</ui.Text>
    </Box>
  );
}

mount(App);
