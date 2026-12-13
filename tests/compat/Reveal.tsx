import { mount, View, Text, signal } from "nsh";
import { Collapsible } from "nsh/base";

const open=signal(false);
mount(()=><View>
  <Collapsible testID="box" open={open()} reveal revealSpring={{stiffness:64,damping:16}}
    content={<View testID="content" style={{height:30}}><Text>Content</Text></View>}>
    <View testID="toggle" style={{height:20}} onPress={()=>open.set(!open())}><Text>Toggle</Text></View>
  </Collapsible>
</View>);
