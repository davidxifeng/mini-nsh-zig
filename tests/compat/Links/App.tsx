import { Text, UrlScheme, View, mount, signal } from "nsh";

const events = signal<string[]>([]);
let stop: () => void;
const changes = UrlScheme.on("change",()=>{throw Error("unexpected browser navigation")});
UrlScheme.setUrl("/here");
for (const address of ["a\u00a0b","n".repeat(16385),"花".repeat(5462)]) {
  let invalid = false;
  try { UrlScheme.setUrl(address); } catch (error) { invalid = error instanceof TypeError; }
  if (!invalid || UrlScheme.url() !== "/here") throw Error("invalid address was published");
}
mount(()=><View>
  <Text onPress={()=>{
    stop=UrlScheme.on("open",({url})=>events.update(rows=>rows.concat(url)));
  }}>Listen</Text>
  <Text onPress={()=>{stop();stop();changes()}}>Stop</Text>
  <Text onPress={()=>events.update(rows=>rows.concat("at "+UrlScheme.url()))}>Read</Text>
  <Text>Seen {events().length} {events()[0]} {events().at(-1)}</Text>
</View>);
