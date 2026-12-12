import { host, mount, signal, Text, View } from "nsh";
import { PuppetGpuView, VrmGpuView } from "livliv-nsh-native/views";
import {
  avatarError, avatarFormat, avatarLoaded, avatarLoading, avatarMetadata, avatarRevision,
  getAvatarController, getAvatarPlayer, getAvatarVrmBody, loadAvatarFromPath, unloadAvatar,
} from "./src/store/avatar";

const { livliv, vrm } = host.params as { livliv: string; vrm: string };
const status = signal("idle");

function check(ok: unknown, message: string) {
  if (!ok) throw Error(message + " " + (avatarError() ?? ""));
}

function verifySelection(path: string) {
  const expected = path === vrm ? "vrm" : "livliv";
  const controller = getAvatarController();
  check(avatarLoaded() && !avatarLoading() && !avatarError(), "load state");
  check(avatarFormat() === expected && avatarMetadata()?.path === path, "store metadata");
  check(controller.metadata === avatarMetadata() && avatarRevision() === controller.revision,
    "store " + expected + " disagrees with controller " + controller.kind);
  check(!!getAvatarVrmBody() === (path === vrm) && !!getAvatarPlayer() === (path === livliv),
    "wrong renderer");
}

async function select(first: string, latest: string) {
  const stale = loadAvatarFromPath(first);
  check(avatarLoading(), "initial request did not start");
  const selected = loadAvatarFromPath(latest);
  const [discarded, chosen] = await Promise.all([stale, selected]);
  check(discarded === null && chosen?.path === latest, "wrong promise won");
  verifySelection(latest);
  status.set(latest === vrm ? "VRM selected" : "LivLiv selected");
}

async function cancel() {
  const pending = loadAvatarFromPath(vrm);
  unloadAvatar();
  check(await pending === null, "cancelled promise");
  check(!avatarLoaded() && !avatarLoading() && !getAvatarPlayer() && !getAvatarVrmBody()
    && getAvatarController().metadata === null, "unload restored a stale renderer");
  status.set("unloaded");
}

async function recover() {
  const pending = loadAvatarFromPath(vrm);
  const invalid = loadAvatarFromPath(livliv + ".missing.livliv");
  const [old, failed] = await Promise.all([pending, invalid]);
  check(!old && !failed && !!avatarError(), "invalid replacement");
  check(getAvatarController().metadata === avatarMetadata() && !!getAvatarPlayer(),
    "failure replaced the visible model");
  await loadAvatarFromPath(livliv);
  verifySelection(livliv);
  status.set("recovered");
}

mount(() => <View>
  <Text testID="vrm" onPress={() => { void select(livliv, vrm); }}>Select VRM</Text>
  <Text testID="livliv" onPress={() => { void select(vrm, livliv); }}>Select LivLiv</Text>
  <Text testID="cancel" onPress={() => { void cancel(); }}>Unload</Text>
  <Text testID="recover" onPress={() => { void recover(); }}>Recover</Text>
  <Text>{status()}</Text>
  <View testID="stage" style={{width:320, height:400}}>
    <If when={avatarFormat() === "livliv"}>
      <PuppetGpuView handle={getAvatarPlayer()!.id} revision={avatarRevision()} style={{flex:1}} />
    </If>
    <If when={avatarFormat() === "vrm"}>
      <VrmGpuView handle={getAvatarVrmBody()!.id} revision={avatarRevision()} style={{flex:1}} />
    </If>
  </View>
</View>);
