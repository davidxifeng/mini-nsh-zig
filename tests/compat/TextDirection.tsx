import { mount, signal, Text, View } from "nsh";

const rtl = signal(false);
const x = signal(-1);
mount(()=><View style={{width:200,direction:rtl()?"rtl":"ltr"}} class="text-start">
  <Text testID="logical" onTextLayout={e=>x.set(e.lines[0].bounds.origin.x)}>Hello</Text>
  <Text testID="fixed" style={{textAlign:"left",writingDirection:"rtl"}}>Hello</Text>
  <Text testID="mixed" class="text-end" style={{writingDirection:"ltr"}}>A<Text>B</Text></Text>
  <Text>{x()<0?"pending":x()>100?"right aligned":"left aligned"}</Text>
  <View testID="flip" onPress={()=>rtl.set(!rtl())}/>
</View>);
