import { Text, View, mount, signal } from "nsh";

interface Entry<T extends { label: string; rank: number }> { item: T; }
function pair<A, B>(a: A, b: B): [A, B] { return [a, b]; }
const first = <T extends { label: string; rank: number },>(...values: T[]): Entry<T> => ({ item: values[0] });
const row = first({ label: "ready", rank: 3 });
const [a, b] = pair<
  { label: string; rank: number },
  { pick: { part: number }; format: (value: number) => string }
>(row.item, { pick: { part: 2 }, format: n => String(n) });

const render = (prefix: string, ...args: [number, number]) => prefix + b.format(args[0] + args[1]);
const bump = signal(0);
function Label<T>(props: { value: T; format: (arg: T) => string }) {
  return <Text>{props.format(props.value)}</Text>;
}

mount(() => (
  <View testID="generic" onPress={(...args: unknown[]) => bump.set(args.length + 1)}>
    <Label<{ left: number; right: number }>
      value={{ left: a.rank, right: b.pick.part + bump() }}
      format={v => render(a.label, v.left, v.right)}
    />
  </View>
));
