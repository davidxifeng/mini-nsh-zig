import { mount, signal, Text, View } from "nsh";
import { Avatar, AvatarGroup } from "nsh/base";

const src = signal("asset:/first.png"), limit = signal(1), log = signal("");
const box = {width:40,height:40};

mount(() => <View>
  <Avatar src={src()} name="林明" style={box} fallbackDelay={100}
    onStatusChange={e => log.update(s=>s+"/"+e.status)}>
    <View testID="mark" style={{position:"absolute",width:5,height:5}}/>
  </Avatar>
  <AvatarGroup limit={limit()} total={2} overflow={<Text>more</Text>}>
    <Avatar name="zoë" style={box} accessibilityLabel="" testID="decorative"/>
    <Avatar name="jane q public" style={box} src="asset:/later.png"
      onStatusChange={e => log.update(s=>s+"+"+e.status)}/>
  </AvatarGroup>
  <View testID="swap" onPress={() => src.set("asset:/second.png")}/>
  <View testID="clear" onPress={() => src.set("")}/>
  <View testID="toggle" onPress={() => limit.update(n => 3-n)}/>
  <Text>{log()}</Text>
</View>);
