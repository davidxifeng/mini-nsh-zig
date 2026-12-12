import { effect, mount, platform, reduceMotion, screenReaderEnabled, signal, Text, View } from "nsh";
import { platform as device, type PlatformInfo } from "nsh/device";
import { reduceMotion as reduced, screenReaderEnabled as reader } from "nsh/accessibility";

const info: PlatformInfo = device;
if (info !== platform || reader !== screenReaderEnabled || reduced !== reduceMotion ||
    info.name !== "macos" || info.os !== "macos" || info.idiom !== "desktop" ||
    !info.desktop || info.catalyst || !/^\d+\.\d+$/.test(info.version) || info.version === "0.0") {
  throw Error("macOS platform");
}
if (info.select({macos: null, desktop: 1}) !== null ||
    info.select({macos: undefined, desktop: 0, native: 1}) !== 0 ||
    info.select({mobile: 1, native: 2, default: 3}) !== 2 ||
    info.select({ios: 2, default: 3}) !== 3 || info.select({mobile: true}) !== undefined) {
  throw Error("platform.select");
}
const motions = signal(0), readers = signal(0);
effect(() => { reduced(); motions.set(motions.peek() + 1); });
effect(() => { reader(); readers.set(readers.peek() + 1); });
mount(() => <View>
  <View testID="tile" class="w-1 h-4 motion-safe:w-4 motion-reduce:w-8" />
  <Text>{reduced() ? "still" : "moving"} {motions()} {reader() ? "reader" : "quiet"} {readers()}</Text>
</View>);
