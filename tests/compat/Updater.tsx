import { Text, signal, mount } from "nsh";
import { checkForExtension, downloadExtension, downloadUpdate, shellInfo } from "nsh/updater";

mount(() => {
  const state = signal("checking");
  let progress = 0;
  const count = () => progress++;
  const controller = new AbortController();
  controller.abort();
  const info = shellInfo();
  info.packages = true;
  const failure = (e: any) => e.code || e.name;
  Promise.all([
    checkForExtension("../escape").catch(failure),
    downloadExtension({ id: "app.tools", version: "1", build: 1 }, count).catch(failure),
    downloadUpdate(count, { signal: controller.signal }).catch(failure)
  ]).then(errors => state.set(errors.join(" ") + " " + progress + " " + shellInfo().packages));
  return <Text>{state()}</Text>;
});
