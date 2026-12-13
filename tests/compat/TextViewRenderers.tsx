import { signal, Text, View, mount } from "nsh";
import { TextView } from "nsh/base";

const swap=signal(false),status=signal("start");
const rich="Hi $a$ + $b$!\n\n$$\nx^2\n$$\n\n![Logo](https://example.invalid/logo)\n\n[![Cover](cover.png)](#cover \"Open\")\n\n:::note[Hello]\ncontent\n:::";
mount(()=><View>
  <TextView markdown={swap()?"new $c$":rich} extensions={[{name:"aside",container:"note"}]}
    renderMath={m=><Text>{(m.display?"block ":"inline ")+m.tex}</Text>}
    renderCustom={n=><Text>{n.name+" "+n.attributes?.label}</Text>}
    renderImage={(i,{link})=><Text>{i.alt+" "+(link?.title??i.src)}</Text>}
    onLinkPress={e=>status.set("link "+e.url)}
    onImagePress={e=>status.set("image "+e.image.alt)}/>
  <Text>{status()}</Text>
  <View testID="swap" onPress={()=>swap.set(!swap())}/>
</View>);
