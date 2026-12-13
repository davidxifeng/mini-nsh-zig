import { mount, signal, Text, View } from "nsh";
import { Menu, MenuItem, Submenu } from "nsh/base";

const picked = signal("ready");
const labels = ["A","B","C","D","E","F","G","H","I","J","K","L"];
function rows(prefix:string) {
  return <Each of={labels}>{label =>
    <MenuItem testID={prefix + label()} disabled={label() === "E"}
      style={{height:label() === "B" ? 30 : 20}} focusStyle={{backgroundColor:"#ff0000"}}
      onSelect={() => picked.set(prefix + label())}><Text>{label()}</Text></MenuItem>
  }</Each>;
}
mount(() => <View>
  <Menu trigger={<View testID="open" style={{width:80,height:30}}><Text>Open</Text></View>}
    margin={5} offset={5} popupStyle={{width:120,padding:5,gap:2,maxHeight:120}}>
    {rows("main")}
    <Submenu trigger={<View testID="branch" style={{height:20}}><Text>More</Text></View>}>
      {rows("child")}
    </Submenu>
  </Menu>
  <Text>Picked {picked()}</Text>
</View>);
