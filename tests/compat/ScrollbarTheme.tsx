import { mount, Scroll, Text, View } from "nsh";
import { Scrollbar } from "nsh/base";

const vertical = {class:"absolute inset-y-0 right-0 w-[10px]",thumbClass:"w-full",accessibilityLabel:"Rail"};
const install = () => Scrollbar.setTheme({mode:"always",vertical});
mount(() => {
  install();
  return <View style={{width:300}}>
    <Scroll testID="pages" style={{height:200}}>
      <View style={{height:1000}}/>
    </Scroll>
    <Text testID="reset" onPress={() => Scrollbar.setTheme(null)}>Reset</Text>
    <Text testID="install" onPress={install}>Install</Text>
  </View>;
});
