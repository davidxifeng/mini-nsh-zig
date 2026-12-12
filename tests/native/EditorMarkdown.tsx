// Copied next to mymd's original provider modules by the macOS app probes.
// Separate typing and the deferred provider refresh for stable trace points.
import { View, mount, signal } from "nsh";
import { Editor } from "nsh/base";
import { markdownDecorations } from "./src/ui/markdownDecorations";
import { themePreset } from "./src/ui/theme";

const palette = themePreset("merino-light").palette;
const tick = String.fromCharCode(96);
const source = Array.from({length:350}, (_,i) =>
  "## Log "+i+"\n\n日誌 **bold** *em* "+tick+"code"+tick+" [link](x) 🍎\n"
).join("\n");
const value = signal(source), decor = signal(source), mode = signal<"color" | "monochrome">("color");
mount(() => <View>
  <Editor testID="md" value={value()} onChange={e => value.set(e.value)}
    style={{height:300,width:520,color:palette.ink}} lineNumbers={false} folding={false} indentGuides={false}
    softWrap scrollBeyondLastLine={false} fontFamily=".AppleSystemUIFont" fontSize={15} lineHeight={24}
    language="markdown" highlighting={mode() === "color"}
    decorations={markdownDecorations(decor(),palette,mode())}/>
  <View testID="mono" onPress={() => mode.set("monochrome")}/>
  <View testID="refresh" onPress={() => decor.set(value())}/>
</View>);
