import { Text, View, signal, mount } from "nsh";
const wide=signal(false),fit=signal(true),first=signal(0),smaller=signal(false);
mount(()=><View>
  <Text testID="title" adjustsFontSizeToFit={fit()} minimumFontScale={0.5}
    style={{fontSize:20,numberOfLines:1,width:wide()?320:50,height:40}}
    onTextLayout={e=>{
      const h=e.lines[0]?.capHeight ?? 0;
      if (!first()) first.set(h);
      smaller.set(h>0 && h<first()*1.5);
    }}>A long headline</Text>
  <Text>small {String(smaller())}</Text>
  <View testID="wide" onPress={()=>wide.set(!wide())}><Text>Resize</Text></View>
  <View testID="fit" onPress={()=>fit.set(!fit())}><Text>Fit</Text></View>
</View>);
