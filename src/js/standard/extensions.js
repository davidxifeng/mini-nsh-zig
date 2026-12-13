import { extensionRecords } from "nsh:rt";

const records = extensionRecords();
let activation;

async function run(api) {
  const results = [];
  for (const record of records) {
    const { id, state } = record;
    if (state !== "trial" && state !== "running") continue;
    try {
      const extension = await import("nsh:ext/" + id + ".js");
      if (typeof extension.default !== "function")
        throw new TypeError("extension '" + id + "' has no default export to activate");
      await extension.default(api);
      results.push({ id, ok: true });
    } catch (error) {
      record.state = "failed";
      let message;
      try { message = String(error) + (error?.stack ? "\n" + error.stack : ""); }
      catch { message = "a value that cannot be shown"; }
      try { console.error("extension " + id + " failed to activate: " + message); } catch {}
      results.push({ id, ok: false, error });
    }
  }
  return results;
}

export const Extensions = {
  list() { return records.map(record => ({ ...record })); },
  activate(api) { return activation ??= run(api); }
};
