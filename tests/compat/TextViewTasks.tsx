import { Text, View, signal, mount } from "nsh";
import { TextView } from "nsh/base";

const status=signal("-"), changed=signal(false);
const doc=TextView.parse("- [x] One\n  - [ ] **Nested**\n- Bare\n\n# More\n\n- [x] End");
const next=TextView.parse("- Bare\n- [ ] Two\n\n# More\n\n- [ ] End");
mount(()=><View>
  <TextView document={changed()?next:doc} styles={{taskMarkerChecked:{backgroundColor:"#ae0000"}}}
    onTaskPress={e=>status.set(e.index+" "+e.checked)}/>
  <View testID="swap" onPress={()=>changed.set(!changed())}/>
  <Text>{status()}</Text>
</View>);
