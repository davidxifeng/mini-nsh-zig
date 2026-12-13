import { cleanup, effect, host, mount, resource, signal, Text, View } from "nsh";
import { Player, VrmBody } from "livliv-nsh-native";
import { PuppetGpuView, VrmGpuView } from "livliv-nsh-native/views";

type Kind = "livliv" | "vrm";
type Job = {kind: Kind, wait?: Promise<void>, invalid?: boolean, paused?: boolean};
const paths = host.params as Record<Kind, string>;
const mounted = signal(true), live = signal(0), cancelled = signal(0);
let release: () => void;

function close(handle: Player | VrmBody) {
  handle.dispose();
  live.update(n => n - 1);
}

function Stage() {
  let retired: Player | VrmBody | undefined;
  const source = signal<Job | null>(null);
  const current = resource(source, async (job, {signal}) => {
    const handle = job.kind === "vrm" ? new VrmBody() : new Player();
    live.update(n => n + 1);
    let loaded = false;
    try {
      await handle.loadFile(paths[job.kind] + (job.invalid ? ".missing.livliv" : ""));
      // Hold only the result. The native loader can finish in either order.
      if (job.wait) await job.wait;
      if (job.paused) handle.pause();
      loaded = true;
      return {kind: job.kind, handle};
    } finally {
      // A cancelled producer still resolves successfully. Only the framework
      // decides which result to publish to the GPU view.
      if (signal.aborted) cancelled.update(n => n + 1);
      if (!loaded || signal.aborted) close(handle);
    }
  });
  effect(() => {
    const model = current();
    if (model) cleanup(() => {
      // Keep the previous handle queryable through the next draw. Disposing
      // immediately would hide a renderer still bound to the old model.
      if (model.kind === "livliv" && mounted()) {
        if (retired) throw Error("previous model not released");
        retired = model.handle;
      } else close(model.handle);
    });
  });
  function hold(kind: Kind) {
    source.set({kind, wait:new Promise<void>(resolve => { release = resolve; })});
  }
  function verify() {
    if (retired) {
      if (retired.stats.views !== 0) throw Error("old model still bound");
      close(retired);
      retired = undefined;
    }
    const stats = current()!.handle.stats;
    if (stats.views !== 1 || stats.frames < 1 ||
        stats.width !== 320 * stats.scale || stats.height !== 400 * stats.scale)
      throw Error("selected model is not drawing " + JSON.stringify(stats));
  }
  return <View>
    <Text testID="verify" onPress={verify}>Check renderer</Text>
    <Text testID="hold-livliv" onPress={() => hold("livliv")}>Hold LivLiv</Text>
    <Text testID="hold-vrm" onPress={() => hold("vrm")}>Hold VRM</Text>
    <Text testID="vrm" onPress={() => source.set({kind:"vrm"})}>VRM</Text>
    <Text testID="livliv" onPress={() => source.set({kind:"livliv"})}>LivLiv</Text>
    <Text testID="paused" onPress={() => source.set({kind:"livliv", paused:true})}>Paused</Text>
    <Text testID="invalid" onPress={() => source.set({kind:"livliv", invalid:true})}>Missing</Text>
    <Text>{current()?.kind} {current.state()}</Text>
    <View testID="stage" style={{width:320, height:400}}>
      <If when={current()?.kind === "livliv"}>
        <PuppetGpuView handle={current()!.handle.id} revision={1} style={{flex:1}} />
      </If>
      <If when={current()?.kind === "vrm"}>
        <VrmGpuView handle={current()!.handle.id} revision={1} style={{flex:1}} />
      </If>
    </View>
  </View>;
}

mount(() => <View>
  <Text testID="remove" onPress={() => mounted.set(false)}>Unmount</Text>
  <Text testID="finish" onPress={() => release()}>Finish old request</Text>
  <Text>live {live()} cancelled {cancelled()}</Text>
  <If when={mounted()}><Stage /></If>
</View>);
