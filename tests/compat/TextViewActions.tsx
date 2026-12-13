import { mount, signal, Text, View } from "nsh";
import { TextView } from "nsh/base";
const version=signal(0), result=signal("");
mount(()=><View style={{width:190}}>
  <TextView markdown={"| A | B |\n|---|---|\n| short | row |"+(version()?"\n| second | row |":"")+
    "\n\n~~~js\nprint("+version()+")\n~~~"}
    tableScrollbar={!!version()} codeBlockScrollbar={false}
    renderTableActions={table=><Text>{"rows "+table.rows?.length}</Text>}
    styles={{tableGrid:{backgroundColor:"#aa00aa"}}}
    codeBlockActions={[{id:"send",label:"Send"}]}
    renderCodeBlockAction={action=><Text>{"action "+action.id}</Text>}
    onCodeBlockAction={e=>result.set(e.id+" "+e.code.code)}/>
  <TextView markdown={"~~~txt\nitem "+version()+"\n~~~"}
    renderCodeBlock={block=><Text>{block.language+"/"+block.code}</Text>}/>
  <Text>{result()}</Text>
  <View testID="change" onPress={()=>version.set(1)}/>
</View>);
