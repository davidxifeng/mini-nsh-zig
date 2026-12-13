import { mount, signal, View, Text } from "nsh";
import { ColorEyeDropper, ColorField, ColorPicker, ColorSwatch } from "nsh/base";

const value = signal("#808080");
const changes = signal(0);
const ends = signal(0);
mount(() => <View>
  <ColorPicker value={value()} format="hsb" onChange={e=>{
    changes.update(n=>n+1);
    value.set(e.value);
  }} onChangeEnd={()=>ends.update(n=>n+1)}>
    <ColorField testID="hex" />
    <ColorField testID="hue" channel="hue" />
    <ColorField testID="sat" channel="saturation" />
    <ColorField testID="hsb" format="hsb" />
    <ColorField testID="lch" format="oklch" />
    <ColorSwatch testID="chip" color="#2563eb" checkerboardColor="silver" style={{width:8,height:8}}>
      <View testID="mark" />
    </ColorSwatch>
    <ColorEyeDropper testID="eye" onPick={()=>{throw Error("unexpected selection");}}/>
  </ColorPicker>
  <Text>Edits{changes()}-{ends()}.</Text>
</View>);
