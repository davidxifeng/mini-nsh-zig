import { mount, signal, View, Text } from "nsh";
import { NumberInput, type NumberInputRef } from "nsh/base";

const ref = signal<NumberInputRef | null>(null);
const value = signal<number | null>(0.1);
const blocked = signal(false);
const log = signal("");
mount(() => <View>
  <Text testID="edit" onPress={() => ref()?.focus()}>Edit</Text>
  <Text testID="disable" onPress={() => blocked.set(true)}>Disable</Text>
  <NumberInput accessibilityLabel="Price" ref={ref} min={-2} max={2} step={0.2}
    disabled={blocked()} value={value()} inputStyle={{width:120,height:32}}
    onChange={e => {
      log.update(s => s+" "+String(e.value));
      if (e.value!==2) value.set(e.value);
    }} onBlur={() => log.update(s => s+" blur")}/>
  <Text>Sent{log()}.</Text>
</View>);
