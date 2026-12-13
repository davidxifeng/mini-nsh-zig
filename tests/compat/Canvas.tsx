import { Animated, AnimatedValue, Canvas, Easing, mount, signal, Text, View } from "nsh";

const width = signal(140), green = signal(false), draws = signal("waiting");
let runs = 0;
const x = new AnimatedValue(10);
Animated.timing(x, {toValue:70, duration:200, easing:Easing.linear}).start();
mount(() => <View style={{width:180,height:160,backgroundColor:"#ffffff"}}>
  <Canvas testID="canvas" style={{width:width(), height:96}} draw={(cx, size) => {
    draws.set("Draw " + (++runs) + " width " + size.width);
    cx.clearRect(0,0,size.width,size.height);
    cx.fillStyle = green() ? "#00ff00" : "#ff0000";
    cx.fillRect(x, 4, 20, 20);
    cx.save();
    cx.translate(38,60);
    const g = cx.createRadialGradient(0,0,0,0,0,22);
    g.addColorStop(1,"#0000ff"); g.addColorStop(0,"white");
    cx.fillStyle = g;
    cx.beginPath();
    cx.arc(0,0,22,0,Math.PI*2);
    cx.fill();
    cx.restore();
    cx.strokeStyle = "black";
    cx.lineWidth = 4;
    cx.stroke();
    cx.fillRect(85,40,30,30);
    cx.clearRect(90,45,20,20);
    cx.beginPath();
    cx.rect(120,40,10,10);
    cx.clip();
    cx.fillStyle = "#000";
    cx.fillRect(115,30,40,40);
  }}/>
  <Text>{draws()}</Text>
  <View testID="slow" onPress={()=>{x.timing(30,{duration:4000,easing:"linear"});}}/>
  <Text testID="paint" onPress={() => green.set(true)}>Paint</Text>
  <Text testID="resize" onPress={() => width.set(160)}>Resize</Text>
</View>);
