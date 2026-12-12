import { mount, View, Text, signal } from "nsh";
import { Popover } from "nsh/base";
const events = signal("");
const hits = signal(0);
mount(() => <View style={{width:400,height:300}}>
  <Popover testID="panel" popupClass="w-40 h-20 transition duration-150" align="start"
    popupStartingClass="opacity-0 scale-95 -translate-y-1" popupEndingStyle={{opacity:0,transform:[{scale:0.9}]}}
    onOpen={() => events.update(s => s+"open")} onClose={() => events.update(s => s+"close")}
    trigger={<View style={{width:120,height:30}} testID="trigger"/>}>
    <Text>Body</Text>
  </Popover>
  <View style={{height:80}} testID="under" onPress={() => hits.update(n => n+1)}/>
  <Text>{events()} {hits()}</Text>
</View>);
