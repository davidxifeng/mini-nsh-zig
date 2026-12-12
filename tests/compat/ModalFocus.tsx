import { mount, signal, View, Text } from "nsh";
import { Dialog, Sheet, Input, Button } from "nsh/base";
const disabled = signal(true);
const nested = signal(false);
mount(() => <View>
  <Input testID="background" defaultValue="Outside"/>
  <Dialog animation="none" class="m-auto w-64 h-64" backdropClass="bg-transparent">
    <Input testID="first" defaultValue="Name"/>
    <Button disabled={disabled()} testID="optional" onPress={() => {}}>Action</Button>
    <View style={{display:"none"}}><Input testID="hidden"/></View>
    <View><Input testID="last" defaultValue="Description"/></View>
    <Button testID="enable" onPress={() => disabled.set(false)}>Enable</Button>
    <Text testID="more" onPress={() => nested.set(true)}>More</Text>
    <Sheet open={nested()} autoFocus={false} onOpenChange={e => nested.set(e.open)}>
      <Input testID="inner" defaultValue="More"/>
    </Sheet>
  </Dialog>
</View>);
