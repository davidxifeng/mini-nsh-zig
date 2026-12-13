import { mount, View, Text, signal } from "nsh";
import { Plot, Line, Pie } from "nsh/base/plot";
const value=signal<number|null>(null),log=signal("");
function report({index}:{index:number|null}) {
  value.set(index);
  log.set(log()+(index??"-"));
}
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
  <Text>{log()}</Text>
  <Text>Index {String(value())}</Text>
</View>);
