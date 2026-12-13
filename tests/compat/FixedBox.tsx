import { Scroll, View, mount, signal } from "nsh";
const fixed = signal(true), clip = signal(false);
mount(() => <View style={{width:260,height:200,padding:20}}>
  <Scroll testID="doc" style={{width:160,height:100}}>
    <View testID="panel" style={{width:160,height:300,padding:20}} onPress={()=>{}}>
      <View class="static" style={{width:100,height:160,overflow:clip()?"hidden":"visible"}}>
        <View testID="abs" class="absolute top-0 left-0 size-[10px]"/>
        <View testID="badge" style={{position:fixed()?"fixed":"absolute",right:10,top:5,width:40,height:30}}
          onPress={()=>fixed.set(false)}/>
      </View>
    </View>
  </Scroll>
  <View testID="clip" onPress={()=>clip.set(true)}/>
  <View testID="restore" onPress={()=>fixed.set(true)}/>
</View>);
