import { mount, nativeModule, Text, View } from "nsh";

// No static base import should be needed, even for a detached archive.
const base = nativeModule<typeof import("nsh/base")>("nsh/base");
if (base !== nativeModule("nsh/base")) throw Error("unstable module");
let message = "";
try { nativeModule("nsh/base\x00other"); }
catch (e) { if (e instanceof ReferenceError) message = "missing"; }
mount(() => <View>
  <Text>{message}</Text>
  <base.Button>Available</base.Button>
</View>);
