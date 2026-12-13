import { mount, signal, Text, View } from "nsh";
import { Input } from "nsh/base";
const hidden=signal(true);
mount(()=><View>
  <Input testID="pass" masked={hidden()} defaultValue="a🦊b" autoComplete="password"
    selectedRange={{start:2,end:3}} caret={false} placeholder="Required"/>
  <Input testID="email" autoComplete="email" selectTextOnFocus defaultValue="mail"/>
  <View testID="toggle" onPress={()=>hidden.set(!hidden())}><Text>Toggle</Text></View>
</View>);
