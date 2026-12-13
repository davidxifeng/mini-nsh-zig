import { mount, signal, Text, View } from "nsh";
const large = signal(false);
const start = signal(-1);
mount(() => <View style={{textIndent:large()?20:12}}>
  <Text testID="inherited" onTextLayout={e=>start.set(e.lines[0].bounds.origin.x)}>Hello</Text>
  <Text testID="relative" class="indent-[2em]" style={{fontSize:large()?20:12,letterSpacing:"-0.125em"}}>Hi</Text>
  <Text testID="absolute" class="indent-4">Words</Text>
  <Text testID="zero" class="indent-4" style={{textIndent:-3}}>Zero</Text>
  <Text>start {start()}</Text>
  <View testID="toggle" onPress={()=>large.set(!large())}/>
</View>);
