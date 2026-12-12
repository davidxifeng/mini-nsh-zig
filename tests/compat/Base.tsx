import { mount, signal, Text, View } from "nsh";
import { Button, Switch, Progress } from "nsh/base";

const checked = signal(false), hits = signal(0);
mount(() => <View>
  <Progress testID="bar" style={{width: 200}} value={checked() ? 100 : 25}
            trackClass="h-2 bg-black" indicatorClass="h-full bg-white"/>
  <Switch checked={checked()} testID="power" onChange={e => checked.set(e.checked)}
          trackClass="w-9 rounded-full bg-border p-0.5 checked:bg-primary"
          thumb={<View testID="dot" class="size-4"/>} thumbClass="size-4 rounded-full bg-card checked:translate-x-4">
    <Text>{checked() ? "On" : "Off"}</Text>
  </Switch>
  <Button testID="hit" busy selected={checked()} class="h-6 selected:h-8"
          onPress={() => hits.update(x => x + 1)}>Save &amp; close</Button>
  <Button testID="locked" disabled={!checked()} onPress={() => hits.set(100)}>
    <Text>Hits {hits()}</Text>
  </Button>
  <Switch testID="frozen" checked disabled={!checked()} accessibilityLabel="Alerts"
    accessibilityState={{expanded:checked()}} classList={{"w-12":true}}
    thumb={<View testID="mark" />} thumbClass="size-3 checked:size-4 disabled:size-2"/>
</View>);
