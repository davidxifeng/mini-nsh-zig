import { mount, View } from "nsh";
import { TitleBar } from "nsh/base";
import { currentWindow, Window } from "nsh/desktop";

function Page() {
  const win = currentWindow();
  return <View>
    <TitleBar testID="top" style={{height:24}}/>
    <TitleBar testID="lower" style={{height:24}}>
      <View testID="button" style={{width:50,height:20}}
        onPress={() => win.set({titleBar:{style:"system"}})}/>
    </TitleBar>
  </View>;
}
mount(() => <Window id="main" activate={false} titleBar={{style:"hidden",height:40}}><Page/></Window>);
