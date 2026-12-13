import { mount, signal, Text, View } from "nsh";
import { Sheet, type SheetDetent } from "nsh/base";

const size = signal<SheetDetent>("medium"), allow = signal(false), count = signal(0);
mount(() => <View>
  <View testID="allow" onPress={() => allow.set(true)}/>
  <Text>Requests {count()}</Text>
  <Sheet defaultOpen testID="panel" detents={["large",{height:80},"medium"]} detent={size()}
    onDetentChange={({detent}) => {
      count.update(n=>n+1);
      if (allow()) size.set(detent);
    }}
    grabber grabberAccessibilityLabel="Resize" grabberStyle={{width:40,height:8,alignSelf:"center"}}
    grabberContent={<View testID="pill" style={{width:16,height:4}}/>}
    footerStyle={{height:40}} footer={<Text>Footer</Text>}>
    <Text>Body</Text>
  </Sheet>
</View>);
