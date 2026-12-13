import { mount, signal, Text, View } from "nsh";
import { Input } from "nsh/base";

const keys=signal(""), range=signal(""), text=signal(""), caret=signal(false);
mount(() => <View style={{paddingTop:42}}>
  <Input testID="notes" multiline style={{width:240,height:60}} value={text()}
    onChange={e=>text.set(e.value)} onKeyPress={e=>keys.update(s=>s+e.key)}
    onSelectionChange={e=>range.set(e.start+"-"+e.end)}
    onCaretMove={e=>caret.set(e.bounds.size.height>0 && e.pageBounds.origin.y-e.bounds.origin.y===42)}/>
  <Text>keys {keys()}</Text>
  <Text>range {range()}</Text>
  <Text>caret {String(caret())}</Text>
</View>);
