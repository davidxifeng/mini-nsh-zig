import { mount, View, signal } from "nsh";
import { TextView, type TextViewStyles } from "nsh/base";

const step = signal(0);
const doc = TextView.parse("1. Apple\n2. Pear\n\n| Name | Price |\n| --- | ---: |\n| Orange | 42 |");
const edited = TextView.parse("- Cherry\n\n| Fruit | Cost |\n| --- | ---: |\n| Mango | 35 |\n| Plum | 44 |");
const styles = (): TextViewStyles => ({
  root: { gap:0 },
  paragraph: { height:20 },
  listItem: { paddingVertical:step()?6:3, backgroundColor:"#eeeeee" },
  listItemContent: { backgroundColor:"#ffeedd" },
  listMarker: { width:26, height:20, color:"#111111" },
  tableRow: { backgroundColor:"#123456" },
  tableHead: { backgroundColor:"#456789" },
  tableCell: { height:32, padding:4, backgroundColor:"#ddee00", borderTopWidth:1 },
  tableHeaderCell: { backgroundColor:"#ffcc00", height:28 },
  math: { color:"red" },
  mathBlock: { marginVertical:4, height:24, backgroundColor:"#ddffdd" },
});

mount(() => <View style={{width:200}}>
  <TextView testID="article" styles={styles()} document={step()===2?edited:doc}/>
  <TextView testID="formula" styles={styles()} document={{blocks:[{type:"math",tex:"x^2"}]}}/>
  <View testID="change" onPress={() => step.set((step()+1)%3)}/>
</View>);
