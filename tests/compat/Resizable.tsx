import { mount, signal, Text, View } from "nsh";
import { ResizablePanel, ResizablePanelGroup } from "nsh/base";

const width = signal(200), hidden = signal(false), locked = signal(false);
const report = signal("none"), count = signal(0);
mount(() => <View style={{width:801,height:360}}>
  <ResizablePanelGroup axis="horizontal" testID="shell" style={{flex:1,minHeight:0}}
    handleStyle={{width:1,backgroundColor:"transparent"}} handleAccessibilityLabel="Adjust sidebar width"
    handleThumbStyle={{width:3,borderRadius:2,backgroundColor:"transparent"}}
    disabled={locked()} onResize={({sizes}) => {
      width.set(sizes[0]); count.update(n => n+1);
    }}>
    <ResizablePanel testID="nav" size={width()} minSize={180} maxSize={420} visible={!hidden()}>
      <Text>Navigator</Text>
    </ResizablePanel>
    <ResizablePanel testID="workspace" minSize={360}>
      <ResizablePanelGroup handleAccessibilityLabel="Resize editor and preview"
        handleStyle={{width:1,backgroundColor:"#f00000"}}
        renderHandle={handle => <Text>{handle.state}</Text>}
        onResize={({sizes}) => report.set(sizes.join("/"))}>
        <ResizablePanel testID="edit" minSize={180}><Text>Editor</Text></ResizablePanel>
        <ResizablePanel testID="preview" minSize={180}><Text>Preview</Text></ResizablePanel>
      </ResizablePanelGroup>
    </ResizablePanel>
  </ResizablePanelGroup>
  <Text>{width()} changes {count()} editor {report()}</Text>
  <Text testID="hide" onPress={() => hidden.set(!hidden())}>Toggle sidebar</Text>
  <Text testID="lock" onPress={() => locked.set(!locked())}>Lock</Text>
</View>);
