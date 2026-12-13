import {View, mount, signal} from "nsh";
import {Plot, PlotAppearScope, Line} from "nsh/base/plot";

const visible=signal(true),epoch=signal(0);
mount(()=><View>
  <PlotAppearScope id={epoch()}>
    <If when={visible()}>
      <Plot data={[{y:1},{y:2}]} y="y" appearGeneration="once" interactive={false}
        motion={{appear:{duration:100,easing:"linear"}}} style={{width:100,height:50}}>
        <Line testID="series"/>
      </Plot>
    </If>
  </PlotAppearScope>
  <View testID="toggle" onPress={()=>visible.set(!visible())}/>
  <View testID="forget" onPress={()=>epoch.update(n=>n+1)}/>
</View>);
