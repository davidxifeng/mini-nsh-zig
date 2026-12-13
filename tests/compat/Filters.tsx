import { setStyle, mount, View, signal, type ViewRef } from "nsh";

let panel: ViewRef;
const phase = signal(0);
const chain = [
  "none", "blur(8px)",
  "contrast(80%) blur(2px) drop-shadow(1px 1px 8px red) brightness(0.8) drop-shadow(0 0 8px)",
  "saturate(180%) opacity(70%) sepia(1) invert(30%) hue-rotate(45deg) grayscale(0.2)",
  "blur(4px)"
];
const red = signal(false);
mount(() => <View style={{color:red()?"#ff000080":"#00ff00"}}>
  <View testID="tile" style={{width:120,height:40,filter:chain[phase()],
    transitionProperty:"filter",transitionTimingFunction:"linear",transitionDuration:200}}/>
  <View testID="panel" ref={r=>panel=r} style={{width:30,height:30,filter:"blur(6px)",backdropFilter:"blur(3px)"}}/>
  <View testID="back" onPress={()=>setStyle(panel.id,{backdropFilter:"blur(10px)"})}/>
  <View testID="front" onPress={()=>setStyle(panel.id,{filter:"none"})}/>
  <View testID="next" onPress={()=>phase.set((phase()+1)%chain.length)}/>
  <View testID="color" onPress={()=>red.set(!red())}/>
</View>);
