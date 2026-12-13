import { mount, Text, View, signal } from "nsh";
import { Button, Toolbar, Toggle, ToggleGroup } from "nsh/base";

mount(() => {
  const on = signal(false);
  const invoked = signal("");
  const calls = signal(0);
  const locked = signal(false);
  const press = (name:string) => {
    invoked.set(name);
    calls.set(calls()+1);
  };
  return <View>
    <Toolbar testID="bar">
      <Button testID="before" onPress={()=>press("before")}>Before</Button>
      <Button testID="skip" disabled onPress={()=>press("skip")}>Skip</Button>
      <ToggleGroup axis="vertical">
        <Toggle testID="mid" pressed={on()} disabled={locked()} onChange={({pressed})=>{on.set(pressed);press("mid");}}>Mark</Toggle>
      </ToggleGroup>
      <Button testID="after" onPress={()=>press("after")}>After</Button>
    </Toolbar>
    <ToggleGroup axis="vertical">
      <Toggle testID="top" pressed onChange={()=>press("top")}>Top</Toggle>
      <Toggle testID="end" onChange={()=>press("end")}>End</Toggle>
    </ToggleGroup>
    <Button testID="lock" onPress={()=>locked.set(true)}>Lock</Button>
    <Text>{`Calls ${calls()} ${invoked()||"none"}`}</Text>
  </View>;
});
