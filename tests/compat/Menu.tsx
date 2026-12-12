import { mount, signal, Text, View } from "nsh";
import { Menu, MenuItem, MenuSeparator } from "nsh/base";

const history = signal("start");
const checked = signal(false), lock = signal(true);
const order = signal(["red","blue"]);
const note = (s:string) => history.update(t => t+" "+s);
mount(() => <View style={{width:500,height:380}}>
  <Menu trigger={<View testID="tools" style={{width:120,height:32}}><Text>Tools</Text></View>}
    offset={5} popupStyle={{width:180}} onOpenChange={e => note(e.reason)}>
    <MenuItem checked={checked()} closeOnSelect={false} checkedStyle={{backgroundColor:"#fac"}}
      testID="check" indicator={<Text>Mark</Text>} indicatorClass="bg-[#aaa] checked:bg-[#fff]"
      onSelect={() => checked.update(x => !x)} style={{height:40}}>
      <Text>Check {String(checked())}</Text>
    </MenuItem>
    <MenuSeparator testID="divider" style={{height:1,marginVertical:3}}/>
    <MenuItem disabled={lock()} onSelect={() => note("disabled")} style={{height:36}}><Text>Locked</Text></MenuItem>
    <Each of={order()}>{item =>
      <MenuItem testID={item()} style={{height:36}} focusStyle={{backgroundColor:"#f00"}}
        onSelect={() => note(item())} closeOnSelect={item() !== "blue"}>
        <Text>{item()}</Text>
      </MenuItem>
    }</Each>
  </Menu>
  <Text>{history()}</Text>
  <Text testID="unlock" onPress={() => lock.set(false)}>Unlock</Text>
  <Text testID="reorder" onPress={() => order.set(["blue","red"])}>Reorder</Text>
</View>);
