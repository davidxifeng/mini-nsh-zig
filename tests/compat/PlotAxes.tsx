import {View, mount, signal} from "nsh";
import {Plot, PlotAxis, Grid, Bar, Line} from "nsh/base/plot";
const aligned=signal(true);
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
</View>);
