import { View, Text, signal, mount } from "nsh";
import { EmojiPicker, type EmojiPickerRef } from "nsh/base";

let api!: EmojiPickerRef, drawn = 0;
const query = signal(""), search = signal(false), shown = signal(true);
const status = signal(""), lit = signal(""), stats = signal("");
const annotations = [{emoji:"👍",label:"賛成",keywords:["いいね"]}];

mount(() => <View>
  {shown() && <EmojiPicker testID="picker" ref={ref=>{if (ref) api=ref;}} style={{width:320,height:190}}
    skinTone="mediumDark" columns={8} recent={["👍","👍🏾","bogus"]} annotations={annotations}
    searchAccessibilityLabel="search" searchable={search()} query={query()}
    searchStyle={{height:30,width:320}} listStyle={{height:160}} itemStyle={{width:40,height:40}}
    renderItem={item=>{drawn++;return <Text>{item.emoji}</Text>;}}
    onQueryChange={e=>query.set(e.query)}
    onHighlightChange={e=>lit.set("lit "+(e.highlighted?.label??"-"))}
    onSelect={e=>status.set([e.base,e.emoji,e.skinTone,e.label].join("/"))}
    empty={<Text>Empty</Text>} onCancel={()=>status.set("cancelled")}/>}
  <View testID="inspect" onPress={async ()=>{
    const item=await api.entry("👍🏻");
    stats.set([await api.matchedCount(),item?.emoji,item?.label,await api.entry("bogus")===null,drawn<200].join("/"));
    drawn=0;
  }}/>
  <View testID="search-on" onPress={()=>search.set(true)}/>
  <View testID="jump" onPress={()=>api.highlight("🏁")}/>
  <View testID="remove" onPress={()=>shown.set(false)}/>
  <Text>{lit()}</Text><Text>{status()}</Text><Text>{stats()}</Text>
</View>);
