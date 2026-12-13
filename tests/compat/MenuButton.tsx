import { mount, Text, signal, View } from "nsh";
import { MenuButton } from "nsh/base";

const id = signal("one"), shown = signal(true), chosen = signal("none");
mount(() => <View>
  <If when={shown()}>
    <MenuButton testID="button" accessibilityLabel="Options"
      items={[
        {id:"", label:"", inline:true, items:[{id:id(),label:"Name",subtitle:"Account"}]},
        {id:"", label:"", inline:true, items:[{id:"locked",label:"Locked",disabled:true}]},
        {id:"", label:"Language", items:[{id:"zh",label:"中文",checked:true}]}
      ]}
      onSelect={({id})=>chosen.set(id)}><Text>Trigger</Text></MenuButton>
  </If>
  <View testID="change" onPress={() => id.set("two")}/>
  <View testID="remove" onPress={() => shown.set(false)}/>
  <Text>{chosen()}</Text>
</View>);
