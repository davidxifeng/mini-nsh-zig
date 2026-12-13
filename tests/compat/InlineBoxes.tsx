import { mount, signal, Text, View, Image } from "nsh";
const shown = signal(true), wide = signal(false), count = signal(0);
const width = signal(200);
mount(()=><View>
  <Text style={{width:width(),height:60,paddingLeft:8,textAlignVertical:"center"}}>
    A{shown() ? <View testID="chip" class="bg-blue-500" onPress={()=>count.update(n=>n+1)}
      style={{width:wide()?44:20,height:16}}/> : null}<Text><Image src={undefined} testID="after" style={{width:8,height:8}}/></Text>
  </Text>
  <Text style={{width:width()}}>🍏<View testID="half" style={{width:"50%",height:10}}/></Text>
  <Text style={{width:200}}>X<View testID="label"><Text>{wide()?"MMMMMM":"M"}</Text></View><View testID="tail" style={{width:6,height:8}}/></Text>
  <Text style={{width:42,numberOfLines:1}}>Plain<View testID="clip" style={{width:30,height:8}}/></Text>
  <Text style={{width:200}}>Y<View testID="static" style={{width:10,height:12}}/></Text>
  <Text>Count {count()}</Text>
  <View testID="toggle" onPress={()=>shown.set(!shown())}/>
  <View testID="wider" onPress={()=>wide.set(!wide())}/>
  <View testID="resize" onPress={()=>width.set(120)}/>
</View>);
