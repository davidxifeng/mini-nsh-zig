import { Image, View, Text, mount, signal } from "nsh";
const uri = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAADAAAAAYCAIAAAAzn+mLAAAAQ0lEQVR4nM3OQQEAIBCAMKSFxY1oDv9XQJZga59LicRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjL8D0wPSowHF7OGUJQAAAABJRU5ErkJggg==";
const src = signal<string | undefined>(uri);
const events = signal("");
const fit = signal<"contain" | "cover">("contain");
const record = (step:string) => events.set(events.peek() + step);

mount(() => <View>
  <Image testID="preview" src={src()} placeholder={uri} blurRadius={src() === uri ? 3 : 0}
    class="object-scale-down" style={{width:96,height:48}}/>
  <Image testID="position" src={src()} fit={fit()} style={{width:80,height:80,
    objectPosition:fit()==="contain"?"left bottom":"right 4px top 50%",
    imageRendering:fit()==="contain"?"pixelated":"auto"}}
    onLoadStart={() => record("[")}
    onLoad={({size}) => record(size.width + "x" + size.height)}
    onError={e => record(e.code ?? (e.message ? "error" : "?"))}
    onLoadEnd={() => record("]")}/>
  <Text>{events()}</Text>
  <View testID="fit" onPress={() => fit.set("cover")}><Text>Cover</Text></View>
  <View testID="clear" onPress={() => src.set(undefined)}><Text>Clear</Text></View>
  <View testID="broken" onPress={() => src.set("data:image/png;base64,AA==")}><Text>Broken</Text></View>
  <View testID="denied" onPress={() => src.set("https://example.invalid/img")}><Text>Denied</Text></View>
  <View testID="reload" onPress={() => src.set(uri)}><Text>Reload</Text></View>
</View>);
