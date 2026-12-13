import { mount, Text, View, signal } from "nsh";

export enum Mode { Off, On = 2, Next, Mask = On | 4, Label = "ready" }
const enum Start { Value = 1 }
export namespace Data {
  export type Key = string;
  const prefix = Mode.Label;
  export let count = Start.Value;
  export function next() { count++; }
  export namespace Inner {
    export const name = Mode[Mode.Next];
  }
  export function label() {
    type Result<T> = { type: T; value: number };
    interface Extra extends Result<string> { label: string }
    const verify = () => {
      type Options = { enabled: boolean | null };
      const settings: Options = { enabled: true };
      const item: Extra = { type : "live", value: count, label: String(prefix) };
      if (!settings.enabled || item.type !== "live") throw Error("local types");
    };
    verify();
    return [prefix, Inner.name, Mode.Mask, count, typeof (Mode as any).ready].join("/");
  }
}
export namespace Data {
  export const title = "Increment";
}
const text = signal(Data.label());
mount(() => <View testID="next" onPress={() => { Data.next(); text.set(Data.label()); }}>
  <Text>{Data.title}</Text>
  <Text>{text()}</Text>
  <Text>{text() && String(Data.count)}</Text>
</View>);
