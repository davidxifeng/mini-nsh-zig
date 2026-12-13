import { mount, signal, View, Text } from "nsh";
import { ToastStack, Toast } from "nsh/base";

const order = signal(["a","b","c"]);
const log = signal("");
const motion = {duration:100,collapsedPeek:5,expandedGap:8,collapsedScaleStep:0.1,collapsedVisible:2};
mount(() => <View>
  <ToastStack testID="stack" style={{width:200}} motion={motion}
    onCancel={()=>log.update(s=>s+"x")}
    onExpandedChange={e=>log.update(s=>s+(e.expanded ? "+" : "-"))}>
    <Each of={order()} key={item=>item}>
      {item=><Toast testID={item()} style={{height:item()==="a"?40:30}}
        onDismissRequest={()=>log.update(s=>s+"!")}>
        <Text>{item()}</Text>
      </Toast>}
    </Each>
  </ToastStack>
  <Text onPress={()=>order.set(["c","b","a"])}>Reverse</Text>
  <Text onPress={()=>order.set([])}>Clear</Text>
  <Text>Log{log()}.</Text>
</View>);
