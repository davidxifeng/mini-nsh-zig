import { Notifications, Text, mount, signal, View } from "nsh";
const events = signal<string[]>([]);
let stop: () => void;
const result = signal("pending");
mount(()=><View>
  <Text onPress={()=>{stop=Notifications.on("press",({id})=>events.update(ids=>ids.concat(id)))}}>Listen</Text>
  <Text onPress={()=>{stop();stop()}}>Stop</Text>
  <Text>Pressed {events().join(",")}</Text>
  <Text>{result()}</Text>
</View>);
async function check() {
  const invalid = [
    Notifications.setBadge(-1), Notifications.setBadge(2**32), Notifications.setBadge(NaN),
    Notifications.show({id:"a",title:""}), Notifications.show({id:"a",title:"Alert",sound:"https://example.invalid/sound.wav"})
  ];
  const names = await Promise.all(invalid.map(p=>p.catch(e=>e.name)));
  if (!names.every(name=>name==="RangeError")) throw Error(String(names));
  const shown = await Notifications.show({id:"a",title:"Alert",silent:true,sound:"asset:/audio/note.wav"});
  result.set("checked "+names.length+" "+shown+" "+await Notifications.requestPermission());
}
check();
