import { mount, View, Text, signal } from "nsh";
import { Plot, Line, PlotAxis } from "nsh/base/plot";
const hover = signal(-1), location = signal("-"), width=signal(200);
const sizes = [signal(0),signal(0),signal(0)];
mount(()=><View>
  <Plot data={[{x:0,y:0},{x:1,y:1}]} x="x" y="y" style={{width:width(),height:120}}
    testID="chart" onLayout={e=>sizes[0].set(e.bounds.size.width)}
    onMouseMove={e=>location.set(e.position.x+"/"+e.position.y)}
    onMouseLeave={()=>location.set("out")} onHoverChange={e=>hover.set(e.index??-1)}>
    <Line testID="line" onLayout={e=>sizes[1].set(e.bounds.size.width)} />
    <PlotAxis testID="axis" placement="bottom" onLayout={e=>sizes[2].set(e.bounds.size.width)}/>
  </Plot>
  <Text>{sizes.map(s=>s()).join("/")} {location()} {hover()}</Text>
  <Text onPress={()=>width.set(240)}>Resize</Text>
</View>);
