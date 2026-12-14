import { If, Scroll, Text, View, mount, signal } from "nsh";
import { Editor, Input } from "nsh/base";

const open = signal(true);
mount(() => <View>
  <View testID="toggle" onPress={() => open.set(!open())}><Text>{open() ? "mounted" : "removed"}</Text></View>
  <If when={open()}>
    <Scroll testID="page" style={{ height: 120 }}>
      <Input autoFocus defaultValue="selection"/>
      <Editor testID="code" language="typescript" defaultValue={"let x = 1;\n".repeat(40)}
        onScroll={() => {}} style={{ width: 240, height: 240 }}/>
    </Scroll>
  </If>
</View>);
