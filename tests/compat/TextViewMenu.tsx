import { mount, signal, If, View, Text } from "nsh";
import { Menu } from "nsh/desktop";
import { TextView } from "nsh/base";

const log=signal("start"), shown=signal(true);
const note=(s:string)=>log.update(v=>v+" "+s);
mount(()=><View>
  <If when={shown()}>
    <TextView testID="doc" markdown="[guide](#go) more" style={{height:40}}
      styles={{root:{fontSize:18,lineHeight:28}}}
      contextMenu={[{id:"openLink",label:"Open"},{id:"copyLink"},{id:"quote",label:"Quote"}]}
      onLinkPress={e=>note("open"+e.url)}
      onContextMenuSelect={e=>note(e.id+(e.url??"-"))}/>
  </If>
  <Text>{log()}</Text>
  <View testID="first" onPress={()=>Menu.popup([{label:"First"}]).then(()=>note("closed"))}/>
  <View testID="remove" onPress={()=>shown.set(false)}/>
</View>);
