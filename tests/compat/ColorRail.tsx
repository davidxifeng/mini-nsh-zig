import { mount, signal, View, Text } from "nsh";
import { ColorPicker, ColorArea, ColorSlider } from "nsh/base";

const mirror = signal(false);
const edits = signal("");
mount(() => <View style={{direction:mirror()?"rtl":"ltr"}}>
  <ColorPicker defaultValue="red" format="hsb" onChangeEnd={e=>edits.set(e.formatted)}>
    <ColorArea testID="panel" accessibilityLabel="Area" class="w-[200px] h-[100px]" thumbClass="size-2" />
    <ColorSlider accessibilityLabel="Value" channel="brightness" class="w-[200px] h-[20px]"
      trackClass="h-full" thumbClass="size-2" />
    <ColorSlider accessibilityLabel="LCH" channel="chroma" colorSpace="oklch" class="w-[200px] h-[20px]"
      trackClass="h-full" thumbClass="size-2" />
  </ColorPicker>
  <Text testID="mirror" onPress={()=>mirror.set(!mirror())}>Mirror</Text>
  <Text>Edit {edits()}</Text>
</View>);
