import { mount, View, Text, signal } from "nsh";
import { Button, Dialog, NavPage, NavStack, createNavStack, type StatusBar } from "nsh/base";

const nav = createNavStack(["root"]);
const page = signal<StatusBar | undefined>({foreground:"dark"});
const open = signal(true);
function App() {
  return <View style={{flex:1}}>
    <Button testID="under" onPress={() => page.set({foreground:"auto", hidden:false})}><Text>Under</Text></Button>
    <Button testID="close" onPress={() => open.set(false)}><Text>Close</Text></Button>
    <Button testID="unset" onPress={() => page.set(undefined)}><Text>Unset</Text></Button>
    <NavStack state={nav}>{() => <NavPage statusBar={page()}><Text>Page</Text></NavPage>}</NavStack>
    <Dialog open={open()} statusBar={{foreground:"light",animated:true}}><Text>Top</Text></Dialog>
  </View>;
}

mount(App);
