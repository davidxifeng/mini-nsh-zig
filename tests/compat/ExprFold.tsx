import { Input, Text, View, mount, signal, cleanup } from "nsh";
type Item = { ok: boolean };
enum Tag { default, class, ok }
let i = 0, a = 6, b = 8, n = 2, m = 4;
const MAX = 3, items = [{ok:true}];
while (i++ < MAX) {}
const val = a++ / n + b++ / m;
const getCount = () => 1, max = 2, other = 5, limit = 1;
if (!(getCount() < max && other > (limit + 1)) || !(a<b && other>(limit))) throw Error("comparison");
// @ts-expect-error TS2483 forbids this annotation. The transpile-only path must preserve "of".
for (const x: Item of items) if (!x.ok) throw Error("for of");
const err = Error("test");
if (!(err as unknown instanceof Error) || !("ok" as string in items[0])) throw Error("assertion");
if (Tag.ok !== 2 || i !== 4 || val !== 5 || i++ < items.length || !/a[!]/.test("a!")) throw Error("tokens");

const count = signal(1);
const source = { get current() { return count() } };
let reads = 0, drops = 0, calls = 0;
function Control(props: any) {
  const r = props.ref;
  const node = <View>
    <Input ref={props.ref}/><Input ref={r}/>
    <Text>{ ( /* getter */ () => props.data.val + "/" + props.value + "/" + props.filter(items[0])) as any }</Text>
    <Text>{() => { reads++; cleanup(() => drops++); return "alive" }}</Text>
  </View>;
  if (props.ref !== undefined || Object.getOwnPropertyDescriptor(props, "filter")?.get) throw Error("forward");
  return node;
}
mount(() => <View>
  <Control data={{ fmt: (x: number) => x.toFixed(2), val: count() }}
    value={source?.["current"]} filter={(x: Item) => x.ok}/>
  <View testID="inc" onPress={ (/* handler */ () => {
    if (reads !== 1 || drops || calls++) throw Error("premature");
    count.set(2);
  })! }><Text>Go</Text></View>
</View>);

export * as ns from "nsh";
