import { mount, Canvas, CanvasGradient, Path2D, View, Text, signal } from "nsh";
const shape = new Path2D();
shape.ellipse(40,40,28,12,Math.PI/2,0,2*Math.PI);
const status = signal("pending");
mount(()=><View style={{backgroundColor:"white"}}>
  <Canvas testID="chart" style={{width:160,height:80}} draw={ctx=>{
    const g = ctx.createConicGradient(0,40,40);
    g.addColorStop(0,"#ff0000"); g.addColorStop(0.49,"#ff0000");
    g.addColorStop(0.51,"#0000ff"); g.addColorStop(1,"#0000ff");
    ctx.fillStyle=g;
    ctx.fill(shape);
    ctx.beginPath();
    ctx.ellipse(120,40,30,18,0,0,Math.PI,true);
    ctx.fillStyle="green";
    ctx.fill();
    if (g instanceof CanvasGradient && ctx.isPointInPath(shape,40,63) && !ctx.isPointInPath(shape,60,40) &&
        ctx.isPointInPath(120,31) && !ctx.isPointInPath(120,49)) status.set("ellipse passed");
  }}/>
  <Text>{status()}</Text>
</View>);
