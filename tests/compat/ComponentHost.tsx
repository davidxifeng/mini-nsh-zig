import { mount, signal, Text, View } from "nsh";
import { Tree, Command, HoverCard, Popover } from "nsh/base";

const events = signal("ready"), width = signal(180);
const layout = signal(0);
const moved = (name:string) => () => events.set(name);
mount(() => <View>
  <Tree testID="tree" items={[{id:"a",label:"Alpha"}]} style={{width:width(),height:75}}
    onLayout={e=>layout.set(e.bounds.size.width)} onMouseEnter={moved("tree enter")}
    onMouseMove={e=>events.set([e.position.x,e.position.y,e.modifiers.shift].join("/"))}
    onMouseUp={e=>events.set("up "+e.button)} onContextMenu={moved("context")}/>
  <Command testID="command" items={[]} searchable={false} style={{width:180,height:60}}
    onMouseEnter={moved("command enter")}/>
  <HoverCard testID="hover" openDelay={5000} trigger={<Text>Hover here</Text>}
    onMouseEnter={moved("hover enter")}><Text>Card</Text></HoverCard>
  <Popover trigger={<Text testID="anchor">Trigger</Text>} onMouseEnter={moved("popover enter")}>
    <Text>Popup</Text>
  </Popover>
  <Text onPress={()=>width.set(210)}>Resize</Text>
  <Text>{layout()} {events()}</Text>
</View>);
