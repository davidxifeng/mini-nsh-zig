import {Text, View, mount, signal} from "nsh";
import {Editor, type EditorRef} from "nsh/base";

let ref!:EditorRef;
let mounts=0;
const placed=signal(true),offset=signal("");
const rows=Array.from({length:12},(_,i)=>"line "+i).join("\n");
mount(()=><View>
  <Editor testID="doc" ref={r=>ref=r} lineNumbers={false} folding={false} indentGuides={false} activeLine={false}
    style={{width:240,height:100}} lineHeight={20} defaultValue={rows} scrollBeyondLastLine={false}
    onScroll={e=>offset.set(e.offset.y+"/"+e.contentSize.height)}
    blocks={placed()?[{id:"top",line:0,height:20},{id:"bottom",line:6,height:20}]:[]}
    renderBlock={b=>{
      const count=++mounts;
      return <View testID={b.id} style={{flex:1}}><Text>{b.id+" "+count}</Text></View>;
    }}/>
  <Text>{offset()}</Text>
  <View testID="prefix" onPress={()=>ref.insert("z\n")}/>
  <View testID="move" onPress={()=>ref.setScrollOffset({x:0,y:160})}/>
  <View testID="unmount" onPress={()=>placed.set(false)}/>
</View>);
