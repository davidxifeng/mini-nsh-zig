import { mount, signal, View, Text } from "nsh";
import { Input } from "nsh/base";
import { currentWindow, Window } from "nsh/desktop";

const escaped = signal<boolean | undefined>(false);
const clicked = signal(0);
function Page() {
  const id = currentWindow().id;
  return <View testID={id} style={{flex:1}}>
    <View style={{height:40,flexDirection:"row"}}>
      <View desktop={{windowDrag:false}} style={{width:80}}/>
      <View testID={id+"-button"} style={{width:80}} onPress={() => clicked.set(clicked()+1)}/>
    </View>
    <View desktop={{windowDrag:true}} style={{width:160,height:40,flexDirection:"row"}}>
      <View testID={id+"-close"} desktop={{windowControl:escaped() === false ? "close" : undefined}} style={{width:80}}/>
      <View testID={id+"-corner"} desktop={{windowResize:escaped() === false ? "topLeft" : undefined}} style={{width:80}}/>
    </View>
    <View desktop={{windowDrag:true}} style={{height:80,flexDirection:"row"}}>
      <View style={{width:60}}><Text>Move</Text></View>
      <View desktop={{windowDrag:escaped()}} style={{width:60}}>
        <View desktop={{windowDrag:true}} style={{height:20}}/>
      </View>
      <View onTouchStart={() => {}} style={{width:60}}/>
      <Input testID={id+"-input"} style={{width:60,height:80}}/>
      <View onPress={() => clicked.set(clicked()+1)} style={{width:60}}/>
    </View>
    <If when={id === "main"}>
      <Text testID="inherit" onPress={() => escaped.set(undefined)}>Inherit</Text>
      <Text testID="launch" onPress={() => Window.open(Page, {id:"pet",kind:"panel",
        focusable:false,activate:false,frame:"none",movable:true,defaultSize:{width:320,height:260}})}>Panel</Text>
      <Text>Clicks {clicked()}</Text>
    </If>
  </View>;
}
mount(() => <Window id="main" activate={false} titleBar={{style:"hidden",height:40}}><Page/></Window>);
