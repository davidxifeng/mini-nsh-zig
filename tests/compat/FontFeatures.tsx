import { mount, signal, Text, View, type ViewRef } from "nsh";

const normal = signal(false);
const result = signal("pending");
let plain: ViewRef, full: ViewRef, spaced: ViewRef, loose: ViewRef, rich: ViewRef;
async function compare() {
  const widths = await Promise.all([plain,full,spaced,loose,rich].map(r=>r.measure().then(m=>m!.bounds.size.width)));
  const [before,after,kern,off,inline] = widths;
  result.set((normal() ? before===after : before+20<after) && kern<off && before+20<inline ?
    (normal()?"reset":"styled") : widths.join(","));
}
mount(()=><View style={{alignItems:"flex-start"}}>
  <Text ref={r=>plain=r} style={{fontSize:48,fontFamily:"Hiragino Sans"}}>Hello</Text>
  <Text ref={r=>full=r} class="font-features-['fwid'_on]" style={{fontSize:48,fontFamily:"Hiragino Sans",
    fontFeatureSettings:normal()?"normal":undefined}}>Hello</Text>
  <Text ref={r=>spaced=r} style={{fontSize:48,fontFamily:"Times New Roman"}}>AV</Text>
  <Text ref={r=>loose=r} style={{fontSize:48,fontFamily:"Times New Roman",fontFeatureSettings:"'kern' off"}}>AV</Text>
  <Text ref={r=>rich=r} style={{fontSize:48,fontFamily:"Hiragino Sans"}}><Text style={{fontFeatureSettings:"'fwid' 1"}}>Hello</Text></Text>
  <Text testID="numbers" class="small-caps lining-nums oldstyle-nums tabular-nums">12</Text>
  <Text style={{fontVariant:"tabular-nums"}}>money <Text style={{fontVariant:["proportional-nums"]}}>figures</Text></Text>
  <View testID="check" onPress={compare}/>
  <View testID="reset" onPress={()=>normal.set(true)}/>
  <Text>{result()}</Text>
</View>);
