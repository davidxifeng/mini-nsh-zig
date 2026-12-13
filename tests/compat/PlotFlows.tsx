import { View, mount, signal } from "nsh";
import { Plot, Sankey } from "nsh/base/plot";
const rows=[{key:"Source"},{key:"Middle"},{key:"Sink"}];
const first={source:0,target:1,value:1};
const choices=[
  [first,{source:1,target:0,value:3}],
  [first,{source:1,target:2,value:2}],
  [{source:1,target:2,value:4},first],
  [{source:1,target:6,value:2}],
  []
];
const step=signal(0);
mount(()=><View>
  <Plot data={rows} style={{width:128,height:100}} motion={{update:{duration:100,easing:"linear"}}}>
    <Sankey testID="flow" links={choices[step()]} nodeWidth={8} nodeLabel="key"
      valueLabel={(d,v)=>d.key+"="+v} linkClass={l=>l.source===0?"stroke-[#ff00ff]":"stroke-[#00ff00]"} />
  </Plot>
  <View testID="next" onPress={()=>step.update(n=>n+1)}/>
</View>);
