import { mount, signal, Text, View } from "nsh";
import { RadioGroup, Radio, Tab, Tabs } from "nsh/base";

const selection = signal("a"), reversed = signal(false), calls = signal(0);
const plans = ["a", "b"];
mount(() => <View>
  <Tabs accessibilityLabel={"当前模式 " + selection()} testID="track" class="flex-row gap-1 h-8" orientation="horizontal" indicatorClass="inset-y-0.5 bg-black">
    <Each of={reversed() ? ["b", "a"] : plans} key={x => x}>
      {entry => <View class="px-1">
        <Tab accessibilityLabel={"Option " + entry()} testID={entry()} selected={selection() === entry()} class="w-10 h-6 selected:h-7"
             onPress={() => selection.set(entry())}><Text>{entry()}</Text></Tab>
      </View>}
    </Each>
  </Tabs>
  <RadioGroup axis="vertical">
    <Each of={["a", "blocked", "b"]}>
      {entry => <Radio testID={"radio-" + entry()} checked={selection() === entry()} disabled={entry() === "blocked"}
          class="h-6 checked:h-8" onChange={e => {
            if (e.checked) selection.set(entry());
            calls.update(n => n + 1);
          }}><Text>{entry()}</Text></Radio>}
    </Each>
  </RadioGroup>
  <Tabs testID="side" orientation="vertical" class="w-10" indicatorStyle={{marginLeft: 2, width: 4}}>
    <Tab class="h-4" selected={selection() === "a"}/>
    <Tab class="h-6" selected={selection() === "b"}/>
  </Tabs>
  <View testID="reorder" onPress={() => reversed.set(!reversed())}/>
  <View testID="clear" onPress={() => selection.set("")}/>
  <Text>Selected {selection()} calls {calls()}</Text>
</View>);
