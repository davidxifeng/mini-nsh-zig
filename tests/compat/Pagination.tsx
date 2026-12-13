import { mount, signal, View, Text } from "nsh";
import { Pagination } from "nsh/base";
const page = signal(5), total = signal(4294967295), calls = signal(0);
const last = signal(0);
mount(() => <View>
  <Pagination page={page()} totalPages={total()} previousAccessibilityLabel="Back" nextAccessibilityLabel="Forward"
    itemClass="focus:opacity-50" onChange={e => {
      calls.update(n => n+1);
      last.set(e.page);
      page.set(e.page);
    }}/>
  <Text>Visits {calls()} last {last()}</Text>
  <Text testID="one" onPress={()=>total.set(1)}>Only</Text>
</View>);
