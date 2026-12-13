import {mount, signal, View, Text} from "nsh";
import {Plot, Treemap} from "nsh/base/plot";

const rows=[
  {name:"Cycle",parent:"Cycle",size:80},{name:"Lost",parent:"Cycle",size:10},
  {name:"Group",size:100},{name:"Orphan",parent:"Missing",size:10},
  {name:"One",parent:"Group",size:10},{name:"Two",parent:"Group",size:10},
  {name:"Zero",parent:"Group",size:0},
];
const point=signal<number|null>(null),swap=signal(false);
mount(()=><View>
  <Plot testID="root" colorScale={{type:"ordinal",range:["#000000"]}} data={swap()?[rows[5],rows[4],rows[3],rows[2]]:rows}
    style={{width:300,height:80}} onHoverChange={e=>point.set(e.index)} motion={{update:{duration:100,easing:"linear"}}}>
    <Treemap testID="tiles" id="name" parent="parent" value="size" paddingTop={12}
      sort="data" label="name" groupLabel="name" inactiveOpacity={0.2} color="name"
      labelClass="data-dark:text-white" groupLabelStyle={{fontSize:9}}/>
  </Plot>
  <Text>{`Hover ${point()}`}</Text>
  <View testID="swap" onPress={()=>swap.set(!swap())}/>
</View>);
