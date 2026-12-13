import { mount, signal, Text, View } from "nsh";
import { DockArea } from "nsh/base";

const changes = signal(0), split = signal(0);
mount(() => <View>
  <DockArea compact={false} style={{width:500,height:200}}
    defaultLayout={{center:{type:"split",axis:"horizontal",children:[
      {type:"tabs",panels:["file"]},{type:"tabs",panels:["preview"]}
    ]}}}
    tabBarClass="h-[24px]" handleAccessibilityLabel="Resize preview"
    renderHandle={handle => <Text>{handle.state}</Text>}
    onLayoutChange={({layout}) => {
      changes.update(n => n+1);
      if (layout.center.type === "split") split.set(layout.center.sizes?.[0] ?? 0);
    }}
    renderPanel={panel => <Text>{panel.id}</Text>}/>
  <Text>{changes()} changes, split {split()}</Text>
</View>);
