import {mount, signal, List, Text, View} from "nsh";
const rows = signal([1,2]);
const listening = signal(true);
const width = signal(200);
const log = signal("");
const horizontal = signal("");
function report({size}: {size:{width:number;height:number}}) {
  log.set(log() + " " + size.width + "x" + size.height);
}
mount(() => <View>
  <List each={rows()} estimatedItemSize={70} style={{width:width(),height:100}}
    onContentSizeChange={listening() ? report : undefined}>
    {item => <View style={{height:20}}><Text>{item()}</Text></View>}
  </List>
  <List each={[1,2,3]} horizontal itemHeight={25} style={{width:60,height:30}}
    onContentSizeChange={({size})=>horizontal.set(size.width+"x"+size.height)}>
    {item => <Text>{item()}</Text>}
  </List>
  <Text>{"sizes" + log()}</Text><Text>{horizontal()}</Text>
  <Text onPress={()=>rows.set([2,1])}>Shuffle</Text>
  <Text onPress={()=>listening.set(!listening())}>Toggle</Text>
  <Text onPress={()=>width.set(210)}>Resize</Text>
  <Text onPress={()=>rows.set([])}>Clear</Text>
</View>);
