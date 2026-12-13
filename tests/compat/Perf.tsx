import { fpsEnabled, mount, perfStats, setFpsEnabled, setFpsMode, Text, View, type PerfStats } from "nsh";

function describe(stats: PerfStats | null) {
  if (!stats) return "No sample";
  if (stats !== perfStats()) throw Error("inconsistent reading");
  return `FPS ${Math.round(stats.fps)} hz ${stats.refreshRate} dropped ${Math.round(stats.dropped * 60)} memory ${(stats.memory ?? 0) > 0}`;
}
mount(() => <View>
  <Text>{fpsEnabled() ? "Measuring" : "Stopped"}</Text>
  <Text>{describe(perfStats())}</Text>
  <Text testID="on" onPress={() => setFpsEnabled(true)}>Start</Text>
  <Text testID="off" onPress={() => setFpsEnabled(false)}>Stop</Text>
  <Text testID="hide" onPress={() => setFpsMode("hidden")}>Hide</Text>
  <Text testID="expand" onPress={() => setFpsMode("expanded")}>Expand</Text>
  <Text testID="pill" onPress={() => setFpsMode("collapsed")}>Pill</Text>
</View>);
