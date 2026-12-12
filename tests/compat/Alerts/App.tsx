import { Text, View, mount, signal } from "nsh";
import { AlertDialog, type AlertDialogOptions } from "nsh/base";

const log = signal("Ready");
function ask(options: AlertDialogOptions) {
  AlertDialog.show(options).then(({action,value}) =>
    log.update(s => s + " " + action + "/" + value));
}
const actions = [
  { id:"cancel", label:"Cancel", role:"cancel" },
  { id:"rename", label:"Rename" }
] as const;
mount(() => <View>
  <Text>{log()}</Text>
  <Text testID="queue" onPress={() => {
    ask({title:"First",actions,input:{defaultValue:"Trip", selectTextOnFocus:true, required:true}});
    ask({title:"Second",actions:[{id:"copy",label:"Copy"},{id:"stop",label:"Stop",role:"cancel"}], presentation:"actionSheet"});
    ask({title:"Third",actions:[{id:"keep",label:"Keep"},{id:"reload",label:"Reload",role:"destructive"}]});
  }}>Queue</Text>
  <Text testID="prompt" onPress={() =>
    ask({title:"Value",actions,input:{placeholder:"Name",required:true}})}>Prompt</Text>
  <Text testID="discard" onPress={() => ask({title:"Discard",actions:[
    {id:"safe",label:"Cancel",role:"cancel"},{id:"discard",label:"Delete",role:"destructive"}
  ]})}>Discard</Text>
</View>);
