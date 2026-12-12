import { Text, View, signal, mount } from "nsh";
import { Editor, type EditorRef, type EditorDefinitionRequest } from "nsh/base";
const response = signal(""), requests: EditorDefinitionRequest[] = [];
let ref!: EditorRef;
mount(() => <View>
  <Editor testID="nav" ref={r => ref=r} defaultValue="one two three" style={{height:80,width:300}}
    onDefinitionRequest={e => {
      requests.push(e);
      response.set([e.id,e.trigger,e.offset,e.range.start.column,e.range.end.column].join("/"));
    }} styles={{definitionLink:{backgroundColor:"#dbeafe"}}}/>
  <Text>{response()}</Text>
  <View testID="first" onPress={() => ref.presentDefinitionLink(requests[0].id,requests[0].range)}/>
  <View testID="last" onPress={() => {
    const e = requests[requests.length-1];
    ref.presentDefinitionLink(e.id,e.range);
  }}/>
  <View testID="jump" onPress={() => ref.run("goToDefinition")}/>
</View>);
