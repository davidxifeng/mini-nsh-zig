import { Scroll, Text, View, signal, mount, type ScrollRef } from "nsh";

const enabled = signal(false), initial = signal(40);
const position = signal(0);
let pane!: ScrollRef;
mount(() => <View>
  <Scroll testID="top" style={{height:100,width:200}} contentInset={{top:8,left:12,bottom:16}}>
    <View testID="hot" style={{width:28,height:20}} onPress={()=>{}}/>
    <View style={{height:200}}/>
  </Scroll>
  <Scroll testID="pane" ref={pane} style={{height:100,width:200}}
    scrollable={enabled()} bounces={false} wheelLineHeight={40}
    contentInset={{top:8,bottom:16}} scrollbarInset={{top:4,right:-1,bottom:40}}
    contentOffset={{y:initial()}} keyboardShouldPersistTaps="handled" keyboardDismissMode="on-drag"
    onScroll={e=>position.set(e.offset.y)}>
    <View style={{height:600}}/>
  </Scroll>
  <Text>Y {position()}</Text>
  <View testID="move" onPress={()=>pane.scrollTo({y:160,animated:false})}/>
  <View testID="enable" onPress={()=>{initial.set(90);enabled.set(true)}}/>
</View>);
