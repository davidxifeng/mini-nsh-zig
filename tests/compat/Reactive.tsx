import {
  If, Text, View, batch, cleanup, computed, context, effect, mount,
  signal, split, untracked, type ViewProps,
} from "nsh";

const Mode = context("outside");
const first = signal(2);
const second = signal(3);
const total = computed(() => first() + second());
const snapshot = computed(() => first() + untracked(second));
const runs = signal(0);
const removed = signal(0);
const visible = signal(true);

effect(() => {
  total();
  untracked(() => runs.update(n => n + 1));
});

function Status() {
  cleanup(() => removed.update(n => n + 1));
  return <Text>Mode {Mode()}</Text>;
}

function Action(props: ViewProps & { label: string }) {
  const [own, rest] = split(props, ["label"]);
  return <View {...rest}><Text>{own.label}</Text></View>;
}

const forward = { testID: "both", onPress: () => batch(() => {
  first.set(10);
  second.set(20);
}) };

mount(() => (
  <>
    <View>
      <Text>Total {total()} snapshot {snapshot()} runs {runs()}</Text>
      <Action testID="second" label={"Second " + second()} onPress={() => second.update(n => n + 1)} />
      <Action {...forward} label="Both" />
      <Action testID="toggle" label="Toggle" onPress={() => visible.set(!visible())} />
      <Mode.Provider value="inside">
        <View>
          <If when={visible()} else={<Text>Hidden</Text>}><Status /></If>
        </View>
      </Mode.Provider>
      <Text>Removed {removed()}</Text>
    </View>
    <Text>Mode {Mode()}</Text>
  </>
));
