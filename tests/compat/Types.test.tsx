// Type-check only. Each expected error must stay an error under strict checking.
import {
  Each, Image, Input, List, Text, View, ROOT_ID, batch, computed, context,
  createText, createView, insert, onInputChange, setStyle, signal, split,
  type Accessor, type Component, type JSX, type NodeRef, type ViewProps,
} from "nsh";

const props: ViewProps & { label: string } = { label: "one", disabled: true };
const [own, rest] = split(props, ["label"]);
const title: string = own.label;
const forwarded: ViewProps = rest;
// @ts-expect-error picked keys are absent from the rest
rest.label;
// @ts-expect-error split accepts only keys in the source
split(props, ["missing"]);

const count = signal(1);
const double: Accessor<number> = computed(() => count() * 2);
const value: number = batch(() => double());
// @ts-expect-error a computed value is read-only
double.set(1);
// @ts-expect-error the signal carries numbers
count.set("1");

const ref = signal<NodeRef | null>(null);
const theme = context("light");
const Badge: Component<{ label: string }> = p => <Text>{p.label}</Text>;
const rows = [{ title: "Row" }] as const;
const page: JSX.Element = (
  <theme.Provider value="dark">
    <View {...forwarded} ref={ref}>
      <Badge label={title} />
      <Input className="p-1" onInputChange={s => s.toUpperCase()} />
      <Each of={rows}>{(row, i) => <Text>{row.title} {i}</Text>}</Each>
      <List of={rows} itemHeight={32}>{(row, i) => <Text>{row().title} {i()}</Text>}</List>
    </View>
  </theme.Provider>
);
// @ts-expect-error a recycled row receives an accessor
const badList = <List of={rows} itemHeight={32}>{row => <Text>{row.title}</Text>}</List>;
// @ts-expect-error Each receives the item directly
const badEach = <Each of={rows}>{row => <Text>{row().title}</Text>}</Each>;
// @ts-expect-error a native image needs a source
const missingSource = <Image />;
// @ts-expect-error unsupported style names are caught
const typo = <View style={{ paddding: 1 }} />;
// @ts-expect-error there are no HTML intrinsics
const html = <div />;
// @ts-expect-error a provider must receive a value of the context's type
const wrongTheme = <theme.Provider value={42} />;

const view = createView();
insert(ROOT_ID, view);
insert(view, createText(String(value)));
setStyle(view, { width: "100%" });
onInputChange(view, text => text.toUpperCase());
// @ts-expect-error event payloads are strings
onInputChange(view, (n: number) => {});
