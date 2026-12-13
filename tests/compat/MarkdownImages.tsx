import { View, Text, mount, signal } from "nsh";
import { TextView } from "nsh/base";

const uri = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAADAAAAAYCAIAAAAzn+mLAAAAQ0lEQVR4nM3OQQEAIBCAMKSFxY1oDv9XQJZga59LicRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjL8D0wPSowHF7OGUJQAAAABJRU5ErkJggg==";
const linked = signal(false), status = signal("ready");
mount(() => <View>
  <TextView testID="image" markdown={linked() ? "[![cover](" + uri + ")](#target)" : "![cover](" + uri + ")"}
    onImagePress={e => { status.set("image " + e.image.alt); linked.set(true); }}
    onLinkPress={e => status.set("link " + e.url)} />
  <TextView markdown="![unresolved](file:///local.png)" />
  <TextView markdown="![invalid](data:image/png;base64,AA==)" />
  <Text>{status()}</Text>
</View>);
