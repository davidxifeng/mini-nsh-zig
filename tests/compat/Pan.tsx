import { mount, PanResponder, signal, Text, View, type GestureResponderEvent } from "nsh";

function sample(timestamp:number, ...xs:number[]):GestureResponderEvent {
  return {timestamp,touches:xs.map(pageX => ({pageX,pageY:0}))} as GestureResponderEvent;
}
function points(...xs:number[]) { return xs.join("/"); }
let record = "";
const direct = PanResponder.create({
  onPanResponderMove:(_,g) => record = points(g.x0,g.moveX,g.dx,g.vx,g.numberActiveTouches),
  onShouldBlockNativeResponder:() => false,
}).panHandlers;
if (direct.onResponderGrant!(sample(0,10)) !== false) throw Error("block policy");
direct.onResponderMove!(sample(100,20));
direct.onResponderStart!(sample(110,20,40));
direct.onResponderMove!(sample(210,30,50));
if (record !== "10/40/20/91/2") throw Error("centroid "+record);

let previous = 0;
const log = signal("");
const pan = PanResponder.create({
  onMoveShouldSetPanResponder:(_,g) => g.dx > 4,
  onPanResponderGrant:(_,g) => {
    if (previous === g.stateID || g.dx !== 0) throw Error("grant");
    previous = g.stateID;
    log.set("grant " + g.x0);
  },
  onPanResponderMove:(_,g) => log.set(points(g.dx,g.dy,g.numberActiveTouches)),
  onPanResponderRelease:(_,g) => log.set("end "+points(g.dx,g.dy,g.numberActiveTouches)),
  onPanResponderTerminate:() => log.set("cancel")
});
mount(() => <View>
  <View testID="pan" {...pan.panHandlers} style={{width:150,height:150}}/>
  <Text>{log()}</Text>
</View>);
