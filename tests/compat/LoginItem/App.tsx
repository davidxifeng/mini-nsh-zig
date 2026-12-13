import { mount, signal, Text } from "nsh";
import { Application } from "nsh/desktop";

const status = signal("waiting");
mount(() => <Text>{status()}</Text>);
async function run() {
  const before: boolean = await Application.launchAtLogin();
  if (before) throw Error("unexpected status");
  for (const enabled of [true, false]) {
    const request: Promise<void> = Application.setLaunchAtLogin(enabled);
    const error = await request.then(() => null, e => e);
    if (error?.code !== "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM") throw Error("unexpected login item result");
  }
  const error = await Application.setLaunchAtLogin(1 as any).then(() => null, e => e);
  if (!(error instanceof TypeError)) throw Error("expected a boolean");
  if (await Application.launchAtLogin()) throw Error("unexpected change");
  status.set("login unavailable");
}
run();
