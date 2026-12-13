import { mount, View, Canvas, CanvasGradient, CanvasRenderingContext2D, Path2D, Text, signal } from "nsh";
const shape = new Path2D("M0 0 L100 0 100 100 Z");
const copy = new Path2D(shape);
shape.addPath(new Path2D("M10 50h20v10h-20Z"));
const circle = new Path2D("M120 20a20 20 0 1 1 40 0a20 20 0 1 1-40 0Z");
const rings = new Path2D();
rings.rect(0,0,40,40);
rings.addPath(rings);
const report = signal("");
let ctx!: CanvasRenderingContext2D;
let gradient!: CanvasGradient;
mount(() => <View>
  <Canvas testID="panel" style={{width:180,height:120}} draw={c=>{
    ctx=c;
    c.roundRect(100,70,40,40,[4,8,6]);
    gradient=c.createLinearGradient(0,0,100,0);
    gradient.addColorStop(0,"red"); gradient.addColorStop(1,"blue");
    c.fillStyle=gradient;
    c.fill(copy);
    c.fill(circle);
    c.fill();
    c.lineWidth=4;
    const dash=[4,2,1];
    c.setLineDash(dash);
    dash[0]=50;
    c.save(); c.lineDashOffset=3; c.setLineDash([2]); c.restore();
    if (c.getLineDash().join(",")!=="4,2,1,4,2,1" || c.lineDashOffset!==0) throw Error("dash state");
    c.stroke(copy);
    c.save(); c.translate(80,50); c.lineWidth=1; c.restore();
  }}/>
  <View testID="query" onPress={()=>{
    const checks = [
      ctx instanceof CanvasRenderingContext2D, gradient instanceof CanvasGradient, shape instanceof Path2D,
      ctx.isPointInPath(copy,75,25), !ctx.isPointInPath(copy,15,55),
      ctx.isPointInPath(shape,15,55), ctx.isPointInPath(circle,140,20),
      ctx.isPointInStroke(copy,50,1), ctx.isPointInPath(120,90), !ctx.isPointInPath(100.5,70.5),
      ctx.isPointInPath(rings,5,5), !ctx.isPointInPath(rings,5,5,"evenodd")
    ];
    report.set("Checks "+checks.filter(Boolean).length);
  }}/>
  <Text>{report()}</Text>
</View>);
