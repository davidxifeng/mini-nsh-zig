import {View, Text, mount, signal} from "nsh";
import {Plot, Area, Line, Bar} from "nsh/base/plot";

const rows=signal([{x:0,y:2},{x:5,y:8},{x:10,y:4}]);
const width=signal(100), stats=signal(0);
let calls=0;
const price=(row:{y:number})=>{calls++;return row.y;};

mount(()=><View>
  <Plot data={rows()} x="x" xScale={{type:"linear"}} yScale={{type:"linear",domain:[0,10]}}
    style={{width:width(),height:100}} interactive={false}>
    <Line y={price} testID="price" curve="stepAfter" style={{stroke:"#ff0000"}} />
    <Area y1="y" y0={1} curve="linear" testID="band" class="fill-[#123456]"/>
  </Plot>
  <Plot data={rows()} xScale={{type:"band",reverse:true}} yScale={{type:"linear",domain:[0,20]}}
    style={{width:120,height:100}}>
    <Bar stack="a" value="y"/>
    <Bar stack="a" value="y" testID="stack"/>
  </Plot>
  <Plot data={rows()} yScale={{type:"band"}} style={{width:100,height:60}}>
    <Bar value="y" testID="across"/>
  </Plot>
  <View testID="resize" onPress={()=>width.set(200)}/>
  <View testID="grow" onPress={()=>rows.set([...rows(),{x:15,y:7}])}/>
  <View testID="count" onPress={()=>stats.set(calls)}/>
  <Text>Reads {stats()}</Text>
</View>);
