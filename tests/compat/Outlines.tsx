import {mount, signal, View, type StateStyle} from "nsh";
const wide = signal(false);
const ring: StateStyle = {outlineWidth:2, outlineOffset:-2, outlineColor:"#ff3300"};
mount(() => <View>
  <View testID="field" focusable style={{width:wide() ? 140 : 100,height:36,borderRadius:8}}
    focusStyle={{...ring,outlineOffset:wide() ? 2 : -2}}/>
  <View testID="toggle" onPress={() => wide.set(!wide())}
    class="outline-2 outline-black -outline-offset-2 hover:outline-4 hover:outline-dashed"
    style={{width:80,height:32,outlineColor:"#ff0066",outlineStyle:wide() ? "none" : "solid"}}/>
</View>);
