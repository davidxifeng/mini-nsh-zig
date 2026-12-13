import {Text, View, mount, signal} from "nsh";
import {Plot, PlotAxis, Cell, Grid, Bar, Line} from "nsh/base/plot";
const aligned=signal(true),selected=signal<number|null>(null);
const cells=[{x:"B",y:"red",v:0},{x:"A",y:"red",v:1},{x:"A",y:"blue",v:0.5},{x:"B",y:"blue",v:null}];
const rows=[{v:100,p:12},{v:200,p:27}];
mount(()=><View>
  <Plot data={rows} xScale={{type:"band"}} alignTicks={aligned()} style={{width:200,height:100}}>
    <Bar value="v"/>
    <Grid ticks={4} testID="grid"/>
    <Line y="p" scale="y2" curve="linear" testID="prices"/>
    <PlotAxis placement="right" scale="y2" format={v=>"price "+v} labelStyle={{height:10,width:50}}/>
  </Plot>
  <View testID="align" onPress={()=>aligned.set(!aligned())}/>
  <Plot data={rows} yScale={{type:"linear",reverse:true,domain:[-1500,1500]}} style={{width:100,height:100}}>
    <PlotAxis placement="left" tickValues={[-2000,-1500,0,1500]} tickStyle={{width:4,height:1}} labelStyle={{height:10,width:40}}/>
  </Plot>
  <Plot testID="map" data={cells} xScale={{type:"band",domain:["A","B"]}} yScale={{type:"band"}}
    colorScale={{type:"sequential",range:["#000000","#ffffff"]}} onHoverChange={e=>selected.set(e.index)}
    style={{width:160,height:80}}>
    <Cell x="x" y="y" value="v" testID="squares" label={d=>d.x+d.y} hoverCellStyle={{borderWidth:1}}
      labelClass="text-black data-dark:text-white" labelStyle={{fontSize:10}} inactiveOpacity={0.2}/>
  </Plot>
  <Text>Selected {String(selected())}</Text>
</View>);
