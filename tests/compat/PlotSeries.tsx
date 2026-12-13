import {View, Text, mount, signal} from "nsh";
import {Plot, Area, Line, Bar, PlotLabel, Pie} from "nsh/base/plot";

const rows=signal([{x:0,y:2},{x:5,y:8},{x:10,y:4}]);
const width=signal(100), stats=signal(0);
let calls=0;
const price=(row:{y:number})=>{calls++;return row.y;};

mount(()=><View>
  <Plot data={rows()} x="x" xScale={{type:"linear"}} yScale={{type:"linear",domain:[0,10]}}
    style={{width:width(),height:100}} interactive={false}>
    <Line y={price} testID="price" curve="stepAfter" style={{stroke:"#ff0000"}} />
    <Area y1="y" y0={1} curve="linear" testID="band" class="fill-[#123456]"/>
    <PlotLabel texts={[{x:5,y:8,text:"High",align:"center",style:{width:30,height:10}}]}/>
  </Plot>
  <Plot data={rows()} xScale={{type:"band",reverse:true}} yScale={{type:"linear",domain:[0,20]}}
    style={{width:120,height:100}}>
    <Bar stack="a" value="y"/>
    <Bar stack="a" value="y" testID="stack" label={row=>"Stack "+row.y}/>
  </Plot>
  <Plot data={rows()} yScale={{type:"band"}} style={{width:100,height:60}}>
    <Bar value="y" testID="across"/>
  </Plot>
  <Plot data={[{k:"one",n:1},{k:"two",n:1},{k:"zero",n:0}]} style={{width:100,height:100}}>
    <Pie value="n" outerRadius={30} label="k" labelLineStyle={{stroke:"#336699"}} labelGap={10}/>
  </Plot>
  <View testID="resize" onPress={()=>width.set(200)}/>
  <View testID="grow" onPress={()=>rows.set([...rows(),{x:15,y:7}])}/>
  <View testID="count" onPress={()=>stats.set(calls)}/>
  <Text>Reads {stats()}</Text>
</View>);
