import { mount, signal, Text, View } from "nsh";
const mode = signal<"uppercase"|"lowercase"|"none">("uppercase");
const word = signal("Straße");
mount(()=><View>
  <Text testID="word" style={{textTransform:mode()}}>{word()}</Text>
  <Text class="capitalize">hello wörld-x  ünd</Text>
  <Text class="lowercase">ΟΣ</Text>
  <Text class="uppercase">ß<Text class="normal-case">Quiet</Text><Text>ü</Text></Text>
  <Text class="uppercase">fixed</Text>
  <View class={mode()}><Text>Inherited<Text class="normal-case">Word</Text></Text></View>
  <View testID="replace" onPress={()=>word.set("Maße")}/>
  <View testID="lower" onPress={()=>mode.set("lowercase")}/>
  <View testID="clear" onPress={()=>mode.set("none")}/>
</View>);
