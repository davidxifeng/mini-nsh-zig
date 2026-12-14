// Type-check only. Each expected error must stay an error under strict checking.
import {
  Each, Image, Input, List, Storage, Text, View, ROOT_ID, batch, computed, context,
  createText, createView, insert, onInputChange, resource, setStyle, signal, split,
  type Accessor, type Component, type JSX, type NodeRef, type ViewProps,
} from "nsh";

// The aggregate fixture project includes the separate Theme app.
declare module "nsh" {
  interface Tokens { title: string }
}

const fresh = resource(async ({signal}) => signal.aborted ? 0 : 1);
const optional: number | undefined = fresh();
// @ts-expect-error no initial value
const required: number = fresh();
const initialized = resource(signal<number | null>(1), async (id, {refetching}) =>
  refetching ? String(id) : id.toFixed(0), {initialValue: ""});
const current: string = initialized();
// @ts-expect-error mutation must preserve the inferred return type
initialized.mutate(123);
const optimistic: string = initialized.mutate("new");
const upload = new Request("http://localhost/", {method:"POST", duplex:"half",body:new ReadableStream<Uint8Array>()});
const duplex: "half" = upload.duplex;

const stopStorage: () => void = Storage.on("change", ({ key, value }) => {
  const changed: string | null = key;
  const next: string | null = value;
  // @ts-expect-error clear sends a null key
  key.toUpperCase();
});
// @ts-expect-error unknown event
Storage.on("set", () => {});
stopStorage();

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

import {
  Scroll, type ComponentProps, type InputRef, type Ref, type ScrollHandler,
} from "nsh";

const inputRef = signal<InputRef | null>(null);
const field: ComponentProps<typeof Input> = {
  ref: inputRef,
  onChange: text => text.toUpperCase(),
  maxLength: 50,
};
const scroll: ScrollHandler = (offset, height) => (offset + height).toFixed();
const form = (
  <Scroll onScroll={scroll} ref={node => node?.id.toFixed()}>
    <Input {...field} />
    <Input ref={node => {
      node.id;
      if (node) {
        // @ts-expect-error node identity is read-only
        node.id = 3;
      }
    }} />
  </Scroll>
);
// @ts-expect-error a callable number signal cannot be used as a node callback
const badSignalRef = <Input ref={count} />;
// @ts-expect-error a ref signal must accept null during cleanup
const noCleanup: Ref = signal<NodeRef>({ id: 4 });
// @ts-expect-error scroll expects an event or a legacy numeric pair
const badScroll = <Scroll onScroll={(y: string) => y} />;
// @ts-expect-error press sends no event object
const badPress = <View onPress={(e: { x: number }) => e} />;
// @ts-expect-error Input takes no children
const badChild = <Input><Text>invalid</Text></Input>;
// @ts-expect-error no image fit beyond the native enum
const badFit = <Image src="image" fit="stretch" />;

function Label<T>(props: { item: T; render: (item: T) => string }) {
  return <Text>{props.render(props.item)}</Text>;
}
const inferred = <Label item={rows[0]} render={row => row.title} />;
// @ts-expect-error generic render receives the inferred item
const invalidLabel = <Label item={rows[0]} render={row => row.missing} />;
// @ts-expect-error the key must be a string or number
const invalidKey = <Each of={rows} key={row => row}>{row => <Text>{row.title}</Text>}</Each>;

const inspectScroll = <Scroll onScroll={e => e.contentSize.height - e.offset.y} />;

import { RichImage, type EditorRef, type EditorProps } from "nsh/base";

// mymd resolves the source in an extension-defined node view.
RichImage.extend({ addNodeView: () => props => {
  const src: string = props.node.attrs.src;
  return <Image src={src} accessibilityLabel={props.node.attrs.alt} />;
} });
declare const codeEditor: EditorRef;
const editorHooks: EditorProps = {
  hardTabs: false, autoIndent: true, autoClose: true, tabSize: 2,
  onLineNumberPress: e => codeEditor.goToLine(e.line),
  foldRanges: [{ startLine: 0, endLine: 5 }],
  onFoldChange: e => codeEditor.setFolds(e.folds),
  onDefinitionRequest: e => codeEditor.presentDefinitionLink(e.id, e.range),
  onHover: e => {
    const command: boolean = e.modifiers.platform;
    const page: string | undefined = e.diagnostics[0]?.codeDescription?.href;
  },
  onCodeActionRequest: e => {
    const x: number | undefined = e.bounds?.pageBounds.origin.x;
  },
};
// @ts-expect-error folds use line indices
codeEditor.foldRange({ start: 0, end: 5 });
// @ts-expect-error provider responses must identify the request
codeEditor.presentDefinitionLink("hover", { start: {line:0,column:0}, end: {line:0,column:3} });
