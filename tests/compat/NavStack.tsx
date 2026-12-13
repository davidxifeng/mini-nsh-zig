import { mount, signal, View, Text } from "nsh";
import { createNavStack, NavStack, NavPage } from "nsh/base";

const nav = createNavStack(["home"]), changed = signal("");
mount(() => <View style={{flex:1}}>
  <NavStack state={nav} onChange={e => changed.set(e.routes.join(","))}>
    {(route,index) => {
      const n = signal(0);
      return <NavPage title={route}>
        <Text testID="count" onPress={() => n.update(v => v+1)}>{route}:{index()}={n()}</Text>
      </NavPage>;
    }}
  </NavStack>
  <Text>Changed {changed()}</Text>
  <Text testID="push" onPress={() => nav.push("copy")}>Push</Text>
  <Text testID="pop" onPress={() => nav.pop()}>Pop</Text>
  <Text testID="root" onPress={() => nav.popToRoot()}>Root</Text>
</View>);
