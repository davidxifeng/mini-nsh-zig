import { mount, signal, View } from "nsh";

const stage = signal(0);
mount(() => <View style={{width:200,height:260,backgroundColor:"white"}}>
  <View testID="polar" style={{position:"absolute",color:"blue",backgroundColor:"oklch(0.7 0.1 30 / 0.5)",
    borderColor:"color-mix(in hsl increasing hue, red, currentColor)"}}/>
  <View testID="wash" style={{width:200,height:80,borderRadius:20,backgroundColor:"blue",
      backgroundImage:stage()===2?"none":"linear-gradient(180deg, rgba(255,255,255,1), transparent)"}}>
    <View style={{width:30,height:20,marginLeft:80,marginTop:16,backgroundColor:"red"}}/>
  </View>
  <View testID="line" style={{width:stage()?100:200,height:40,backgroundColor:"#000",color:stage()?"#ff0000":"#00ffff",
    backgroundImage:"linear-gradient(90deg, transparent, currentColor, transparent)"}}/>
  <View testID="stack" style={{width:200,height:60,
    backgroundImage:"linear-gradient(to right, red 0% 50%, transparent 50%), linear-gradient(blue, blue)"}}/>
  <View testID="angle" style={{width:200,height:60,backgroundImage:"linear-gradient(to bottom right, black, white)"}}/>
  <View testID="tiles" style={{position:"absolute",left:64,top:180,width:100,height:60,
      backgroundImage:stage()===0?"repeating-linear-gradient(90deg,red 0%,blue 25%)":stage()===1?
        "radial-gradient(circle closest-side,red,blue)":"conic-gradient(from 90deg at 25% 75%,red,blue)",
      clipPath:stage()===1?"inset(5px round 4px)":"none",
      maskImage:stage()===2?"none":"linear-gradient(black 70%,transparent)"}}/>
  <View style={{position:"absolute",left:166,top:0,color:stage()?"#ff0000":"#00ff00"}}>
    <View testID="current" class="size-4 bg-[currentColor] border border-[currentColor]/50"/>
    <View testID="mixed" class="size-4 bg-[color-mix(in_srgb,currentColor_50%,#0000ff)]"/>
    <View testID="stripe" class={stage()===2?"size-4 bg-none":"size-4 bg-[image:linear-gradient(to_right,currentColor,blue)]"}
      style={{maskImage:"linear-gradient(transparent,black)"}}/>
    <View testID="override" class="size-4 bg-[radial-gradient(red,blue)]"
      style={stage()?{}:{backgroundImage:"none"}}/>
    <View testID="ink" style={{width:12,height:12,backgroundColor:"currentColor"}}/>
  </View>
  <View testID="next" onPress={() => stage.set(stage()+1)}/>
</View>);
