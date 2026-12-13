import { mount, signal, Scroll, View, Text, type ViewRef } from "nsh";
import { Dialog, Popover, type Placement } from "nsh/base";
const position = signal("none"), state = signal("idle"), log = signal("events");
const side = signal<Placement>("top"), allowed = signal(false);
const modal = signal(false), active = signal(false), external = signal(false);
const anchor = signal<ViewRef|null>(null);
const note = (s:string) => log.update(value => value+" "+s);
mount(() => <View style={{width:"100%",height:"100%"}}>
  <Scroll testID="scroll" style={{height:180}}>
    <View style={{height:500,paddingHorizontal:20,paddingTop:60}}>
      <Popover placement={side()} align="end" offset={6} margin={30} testID="popup"
        anchor={external() ? anchor() : null}
        onOpenChange={({open,reason}) => state.set(String(open)+" "+reason)}
        onOpen={() => note("open")} onClose={() => note("close")} onCancel={() => note("cancel")}
        closeOnPressOutside={allowed()} closeOnEscape={allowed()}
        onPosition={({placement,bounds,available}) => position.set(
          [placement,bounds.origin.x,bounds.origin.y,available.width,available.height].join(" "))}
        popupStyle={{width:80,height:50}} popupClass="bg-[#123456]"
        trigger={<View testID="trigger" style={{height:30}}><Text>PopTrigger</Text></View>}>
        <Text testID="inside" onPress={() => note("inside")}>Body</Text>
      </Popover>
      <View style={{height:25}} testID="after"/>
    </View>
  </Scroll>
  <View ref={anchor} style={{width:125,height:40,marginLeft:80}}/>
  <View testID="outside" style={{height:40}} onPress={() => note("outside")}><Text>Elsewhere</Text></View>
  <Text>{position()}</Text><Text>{state()}</Text><Text>{log()}</Text>
  <Text testID="allow" onPress={() => allowed.set(true)}>Allow</Text>
  <Text testID="external" onPress={() => external.set(true)}>Anchor</Text>
  <Text testID="right" onPress={() => side.set("right")}>Right</Text>
  <Text testID="dialog" onPress={() => modal.set(true)}>Show dialog</Text>
  <Dialog open={modal()} animation="none" style={{width:200,height:160,margin:"auto"}} backdropClass="bg-transparent">
    <Popover testID="nested" open={active()} onOpenChange={e => active.set(e.open)} align="start"
      popupStyle={{width:100,height:70}} trigger={<View style={{height:40}}><Text>Nested</Text></View>}>
      <Text>Menu</Text>
    </Popover>
  </Dialog>
</View>);
