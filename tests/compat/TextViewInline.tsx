import { signal, View, Text, mount } from "nsh";
import { TextView } from "nsh/base";

const suffix=signal("🍎"), changed=signal(false), link=signal("none");
function tag() { return <Text style={{color:"#009900"}}>static</Text> }
mount(()=><View>
  <TextView testID="article" selectable
    markdown={changed()?"No tags":"Hello **from** @maya and #tag [next](#go)"}
    extensions={[{name:"mention",pattern:"@(\\w+)"},{name:"tag",pattern:"#tag"}]}
    onLinkPress={e=>link.set(e.url)}
    renderCustom={n=>n.name==="tag"?tag():<Text style={{color:"#dd0022"}}>{n.attributes?.["1"]+suffix()}</Text>}/>
  {tag()}
  <Text>{link()}</Text>
  <View testID="change" onPress={()=>suffix.set("!")} />
  <View testID="swap" onPress={()=>changed.set(!changed())}/>
</View>);
