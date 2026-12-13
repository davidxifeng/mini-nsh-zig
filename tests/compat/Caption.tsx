import { mount, Canvas, Text, View, signal } from "nsh";
const measured = signal("");
mount(() => <View style={{width:200,height:130,backgroundColor:"#ffffff"}}>
  <Canvas testID="caption" style={{width:200,height:90}} draw={ctx=>{
    const old = ctx.measureText("Hello");
    ctx.font = "bold 24px sans-serif";
    ctx.fillStyle = "#ff0000";
    ctx.fillText("Hello",12,30);
    ctx.save();
    ctx.font = "12pt Menlo";
    ctx.textAlign = "right";
    ctx.strokeStyle = "#0000ff";
    ctx.strokeText("ABCDE",180,60,32);
    ctx.restore();
    ctx.font = "invalid";
    const m = ctx.measureText("Hello");
    measured.set(m.width>old.width && ctx.font==="bold 24px sans-serif" && m.fontBoundingBoxAscent>0 ? "Measured" : "Bad");
    ctx.fillStyle = "#008000";
    ctx.fillText("UTF-8 below the clip 日本語テスト a long string split across records",5,120);
  }}/>
  <Text>{measured()}</Text>
</View>);
