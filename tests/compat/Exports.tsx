// Independent contract. Intentional public changes should update this snapshot.
// tsc checks the keys against the declaration. QuickJS checks the live namespace.
import * as NSH from "nsh";

const functions = {
  lifecycle: 0, wakeCount: 0, network: 0, accentColor: 0,
  localeSettings: 0, fontScale: 0, setFontScale: 1, horizontalSizeClass: 0, verticalSizeClass: 0, pixelRatio: 0, reservedRegions: 0,
  safeArea: 0, safeAreaInsets: 0, keyboardFrame: 0,
  registerFont: 1, appInfo: 0, inputModality: 0, fpsEnabled: 0, setFpsEnabled: 1, setFpsMode: 1, perfStats: 0,
  announce: 1, setAccessibilityFocus: 1, reduceMotion: 0, screenReaderEnabled: 0, openUrl: 1, nativeModule: 1, token: 1, colorScheme: 0, setTheme: 1, setColorScheme: 1,
  setSnapToWindowMargin: 1, windowSize: 0, locale: 0, signal: 1, computed: 1, resource: 3, effect: 1, context: 1, batch: 1, untracked: 1,
  createMotion: 1, AnimatedNode: 1, AnimatedValue: 1, createAnimatedValue: 1, ErrorBoundary: 1, cleanup: 1, onCleanup: 1, split: 2, mount: 1,
  Sound: 0, AudioPlayer: 1, Canvas: 1, CanvasRenderingContext2D: 0, CanvasGradient: 0, Path2D: 1, OffscreenCanvas: 2, Shader: 1, ShaderEffect: 1, ShaderTransition: 1, ScreenEffect: 1, ScreenTransition: 1, nativeComponent: 2, gpuView: 2, shadersAvailable: 0,
  View: 1, Text: 1, Input: 1, Scroll: 1, Image: 1, Video: 1, WebView: 1, Overlay: 1, If: 1, Each: 1, List: 1,
  createView: 0, createText: 1, createInput: 1, insert: 3, remove: 1, deleteNode: 1,
  setText: 2, setStyle: 2, setClass: 2, setDisabled: 2, setInputValue: 2,
  setInputPlaceholder: 2, setInputMaxLength: 2, onPress: 2, onInputChange: 2,
} satisfies Record<Exclude<keyof typeof NSH, "ROOT_ID" | "PanResponder" | "Easing" | "Animated" | "motions" | "LayoutAnimation" | "Storage" | "host" | "keymap" | "Picker" | "Keyboard" | "Notifications" | "UrlScheme" | "Clipboard" | "platform">, number>;

const names = Object.keys(NSH);
if (NSH.ROOT_ID !== 1 || names.length !== Object.keys(functions).length + 15 || NSH.Keyboard.dismiss.length !== 0 || NSH.Notifications.on.length !== 2 || NSH.Notifications.show.length !== 1 || NSH.UrlScheme.on.length !== 2 || NSH.UrlScheme.url.length !== 0 || NSH.UrlScheme.setUrl.length !== 2 || NSH.PanResponder.create.length !== 1 || NSH.Easing.sample.length !== 2 || NSH.Picker.pickFiles.length !== 1 || NSH.platform.select.length !== 1 || NSH.Clipboard.readText.length !== 0 || NSH.keymap.bind.length !== 3 || NSH.host.on.length !== 2 || NSH.Storage.setItem.length !== 2) {
  throw Error("Unexpected public namespace " + names);
}
for (const name of Object.keys(functions)) {
  const key = name as keyof typeof functions;
  const fn = NSH[key];
  if (typeof fn !== "function" || fn.length !== functions[key]) {
    throw Error("Unexpected export or arity " + key);
  }
}

if (!NSH.locale() || NSH.locale().includes("_")) throw Error("Invalid locale");
const view = NSH.createView();
NSH.insert(NSH.ROOT_ID, view);
const label = NSH.createText("Exports checked");
NSH.insert(view, label);
NSH.onPress(view, () => NSH.setText(label, "Native handler checked"));
