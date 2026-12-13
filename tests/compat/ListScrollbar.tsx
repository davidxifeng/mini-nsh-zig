import { List, mount, Text, View } from "nsh";
import { Scrollbar } from "nsh/base";

const rows = Array.from({length:10000}, (_,i) => i);
const install = () => Scrollbar.setTheme({mode:"always",vertical:{
  class:"absolute inset-y-0 right-0 w-[10px]",thumbClass:"w-full",accessibilityLabel:"ListRail"
}});
mount(() => {
  install();
  return <View style={{width:300}}>
    <List testID="rows" of={rows} itemHeight={20} style={{height:200}}>
      {row => <Text testID={"row-"+row()}>{row()}</Text>}
    </List>
    <Text testID="reset" onPress={() => Scrollbar.setTheme(null)}>Reset</Text>
    <Text testID="install" onPress={install}>Install</Text>
  </View>;
});
