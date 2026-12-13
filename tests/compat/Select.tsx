import { View, Text, signal, mount } from "nsh";
import { Select } from "nsh/base";
const value = signal("b"), changes = signal(0), event = signal("");
const items = [
  {value:"a", title:"Apple", group:"Fruit"},
  {value:"bad", title:"Locked", group:"Fruit", disabled:true},
  {value:"b", title:"Berry", group:"Fruit"},
  {value:"c", title:"Carrot"},
];
mount(() => <View style={{paddingTop:140}}>
  <Select items={items} value={value()} testID="picker" accessibilityLabel="Choose"
    trigger={<View accessibilityState={{invalid:true,busy:true}} style={{width:180,height:32}}><Text>Choose</Text></View>}
    onOpenChange={({open,reason})=>event.set(String(open)+" "+reason)}
    onChange={e=>{changes.set(changes()+1); value.set(e.value ?? "");}}
    itemClass="h-[32px] focus:bg-[#ff0000] disabled:bg-[#888888]"
    groupStyle={{height:20}} popupStyle={{width:180}}/>
  <Text>{value()}/{changes()}</Text><Text>{event()}</Text>
</View>);
