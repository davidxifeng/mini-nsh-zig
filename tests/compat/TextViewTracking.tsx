import {mount, signal, View} from "nsh";
import {TextView} from "nsh/base";
const spaced = signal(false);
mount(() => <View>
  <TextView testID="preview" style={{width:124}} markdown="# ABCD **EFGH**"
    styles={{
      heading1:{fontSize:16,fontWeight:600,lineHeight:24,letterSpacing:spaced() ? 12 : -0.3},
      strong:{letterSpacing:-0.2}
    }}/>
  <View testID="change" onPress={() => spaced.set(!spaced())}/>
</View>);
