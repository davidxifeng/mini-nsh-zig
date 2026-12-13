import { mount, signal, Text, View, Input, List } from "nsh";

const flip = signal(false);
mount(() => <View style={{width:220,height:320,backgroundColor:"white"}}>
  <View testID="panel" style={{width:140,height:80,backgroundColor:"#eee",borderRadius:16,
    borderWidth:4,borderLeftWidth:flip()?0:12,borderBottomWidth:8,borderRightWidth:6,
    borderColor:"#ff0000",borderLeftColor:"#0000ff",borderRightColor:"#00ff00"}}>
    <View testID="inside" style={{height:12}}/>
  </View>
  <View testID="strip" class="border-y-4 border-l-[6px] border-[#ff0000] border-l-[#0000ff]"
    style={{width:140,height:50,borderTopWidth:0}}>
    <View testID="inner" style={{height:12}}/>
  </View>
  <Text testID="quote" style={{width:160,height:34,paddingLeft:4,borderRightWidth:2,
    borderLeftWidth:flip()?4:8,borderLeftColor:"#444"}}>Quote</Text>
  <Input testID="entry" style={{width:160,height:40,borderLeftWidth:9,borderRightWidth:1,paddingLeft:2}}/>
  <List testID="rows" each={[0,1,2]} estimatedItemSize={20}
    style={{width:160,height:60,borderLeftWidth:6,borderRightWidth:2,borderTopWidth:3}}>
    {(_,index) => <View testID={"row-"+index()} style={{height:20}}/>}
  </List>
  <View testID="plain" class="border border-[#00ff00]" style={{height:22,borderWidth:0}}/>
  <View style={{direction:flip()?"rtl":"ltr"}}>
    <View testID="custom" style={{height:30,width:160,backgroundColor:"red",borderRadius:4,
      borderTopStartRadius:10, borderWidth:2, borderStartWidth:5,borderStyle:flip()?"dotted":"dashed"}}/>
    <View testID="curve" style={{height:4,borderRadius:2,borderCurve:flip()?"circular":"continuous"}} />
  </View>
  <View testID="change" onPress={() => flip.set(!flip())}/>
</View>);
