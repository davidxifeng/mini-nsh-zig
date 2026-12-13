import { mount, signal, Text, View } from "nsh";
import { DiffView, type DiffViewRef } from "nsh/base";

const lines = Array.from({length:5000},(_,i) => "row " + i + "\n").join("");
const old = "before\n" + lines + "last";
const next = "after\n" + lines + "last\n";
const state = signal("ready");
let ref!:DiffViewRef;
const check = async () => {
  const ranges = await ref.hunks();
  const stats = await ref.stats();
  const {y} = await ref.scrollOffset();
  state.set([ranges.map(r=>r.newStart).join(","),stats.added,stats.deleted,y].join("/"));
};
const stats = DiffView.stats("alpha\n beta\n","alpha\nbeta\n",{ignoreWhitespace:true});
mount(()=><View>
  <DiffView ref={r=>{if(r)ref=r}} style={{width:360,height:100}} layout="unified"
    oldValue={old} newValue={next} contextLines={2}
    renderSeparator={s=><Text>{"hidden "+s.lines}</Text>}/>
  <Text>{state()+"/"+stats.hunks}</Text>
  <View testID="inspect" onPress={check}/>
  <View testID="all" onPress={()=>ref.expandAll()}/>
  <View testID="collapse" onPress={()=>ref.collapseAll()}/>
  <View testID="to" onPress={()=>ref.setScrollOffset({x:0,y:80040})}/>
  <View testID="revert" onPress={()=>ref.revertHunk(0)}/>
  <View testID="keep" onPress={()=>ref.acceptHunk(0)}/>
</View>);
