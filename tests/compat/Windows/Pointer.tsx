import { mount, signal, View, Text } from "nsh";
import { Popover } from "nsh/base";
import { Window, currentWindow, Menu } from "nsh/desktop";

const event = signal("Start");
function Page() {
  const id = currentWindow().id;
  return <View testID={id} style={{flex:1,padding:20}}>
    <Popover placement="bottom" offset={0} align="start" testID={id+"-popup"}
      popupStyle={{width:100,height:50}}
      trigger={<View testID={id+"-trigger"} style={{height:40}}><Text>Show {id}</Text></View>}>
      <View testID={id+"-item"} style={{height:40}} onPress={() => event.set(id+" selected")}/>
    </Popover>
    <View testID={id+"-target"} style={{height:50,marginTop:80}}
      onPress={() => event.set(id+" pressed")}
      onTouchStart={e => event.set(id+" start "+e.locationX+"/"+e.locationY)}
      onTouchMove={e => event.set(id+" move "+e.locationX+"/"+e.locationY)}
      onTouchEnd={() => event.set(id+" end")}
      onContextMenu={e => {
        event.set(id+" context "+e.pagePosition.x+"/"+e.pagePosition.y);
        void Menu.popup([{label:"Choose", onSelect:() => event.set(id+" menu")}]);
      }}/>
    <If when={id === "main"}>
      <Text testID="launch" onPress={() => Window.open(Page, {id:"panel",kind:"panel",title:"Tools",
        activate:false,defaultSize:{width:320,height:300}})}>Show panel</Text>
      <Text>{event()}</Text>
    </If>
  </View>;
}
mount(() => <Window id="main" activate={false}><Page /></Window>);
