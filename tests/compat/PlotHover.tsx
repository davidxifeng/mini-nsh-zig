import { mount, View, Text, signal } from "nsh";
import { Plot, Line, Pie, Dot, Rule, RadialLine, RadialGrid } from "nsh/base/plot";
const value=signal<number|null>(null),log=signal("");
function report({index}:{index:number|null}) {
  value.set(index);
  log.set(log()+(index??"-"));
}
const extra=signal(false);
const rows=[{x:20,y:3},{x:10,y:4},{x:10,y:6},{x:40,y:0}];
mount(()=><View>
  <Plot testID="graph" data={rows} xScale={{type:"linear",domain:[0,40],reverse:true}} x="x" y="y"
    onHoverChange={report} accessibilityLabel="Series" style={{width:200,height:100}}
    tooltipContent={<View testID="tip" style={{width:40,height:16}}/>}
    tooltipPlacement="pointer" tooltipOffset={6} dotClass="size-2">
    <Line/>
  </Plot>
  <Plot testID="pie" data={rows} style={{width:100,height:100}} onHoverChange={report}>
    <Pie value="y" innerRadius="40%" outerRadius="80%" cornerRadius={2} padAngle={0.1}/>
  </Plot>
  <Plot testID="overlap" data={[{v:1,r:25},{v:1,r:10}]} y="v" x={()=>0}
    xScale={{type:"linear"}} onHoverChange={report} style={{width:100,height:100}}>
    <Rule testID="rule" base={0} inactiveOpacity={0.4}/>
    <Dot testID="dots" r="r" hitRadius={0} inactiveOpacity={0.3}/>
  </Plot>
  <Plot testID="radar" data={rows} yScale={{type:"linear",domain:[0,6]}} style={{width:100,height:100}}
    onHoverChange={report}>
    <RadialGrid spokes testID="spokes" innerRadius={5}/>
    <RadialLine radius="y" curve="natural" closed dot dotClass="size-1" testID="smooth"/>
    <If when={extra()}><RadialLine radius="y" startAngle={Math.PI/2} endAngle={2.5*Math.PI} testID="extra"/></If>
  </Plot>
  <Plot testID="branch" data={rows} y="y" interactive={false} style={{width:80,height:40}}>
    {extra() && <Line testID="extra-line"/>}
  </Plot>
  <View testID="toggle" onPress={()=>extra.set(!extra())}/>
  <Text>{log()}</Text>
  <Text>Index {String(value())}</Text>
</View>);
