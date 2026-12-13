import { mount, Scroll, View, Text, signal } from "nsh";
import { TextView, type TextViewRef } from "nsh/base";

const source = "**a🌸bc**\n\n*B*\n\nC\n\nD\n\n- one\n- two\n- three\n- four\n\nE\n\nF";
const at = TextView.plainText(TextView.parse(source)).indexOf("three");
const ranges = [{start:at,end:at+5},{start:2,end:4},{start:3,end:5}];
const current = signal(1), changed = signal(false), result = signal("");
let doc: TextViewRef;
let unaffected = 0;
const styles = {
  root:{gap:0}, paragraph:{height:20}, strong:{backgroundColor:"#cccccc"},
  currentSearchMatch:{backgroundColor:"#ee0011"}, searchMatch:{backgroundColor:"#0022ee"},
  get emphasis() { unaffected++; return {fontSize:14} }
};
mount(()=><View>
  <Scroll testID="pane" style={{width:200,height:60}}>
    <TextView ref={r=>{if(r) doc=r}} testID="doc" markdown={changed()?"**a🌸bd**":source}
      searchMatches={ranges} currentSearchMatch={current()} styles={styles}/>
  </Scroll>
  <View testID="find" onPress={()=>{
    const before=unaffected;
    current.set(0);
    doc.revealRange({start:at+1,end:at+1});
    requestAnimationFrame(()=>result.set(before && before===unaffected ? "retained" : "rebuilt"));
  }}/>
  <View testID="last" onPress={()=>doc.revealRange({start:1000,end:1000})}/>
  <View testID="top" onPress={()=>doc.revealRange({start:0,end:0})}/>
  <View testID="change" onPress={()=>changed.set(true)}/>
  <View testID="invalid" onPress={()=>{
    try { doc.revealRange({start:-1,end:1}) }
    catch (e) { if(e instanceof TypeError) result.set("invalid range") }
  }}/>
  <Text>{result()}</Text>
</View>);
