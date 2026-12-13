import { expect, open, test } from "nsh/test";

// The driver supplies a new vault per scenario and checks its bytes afterwards.
for (const [scenario, vault] of Object.entries(__VAULTS__)) {
  test(scenario, async () => {
    const key = "vault.lastNote:" + vault;
    const app = await open("./App.tsx", {
      platform: "macos", locale: "en-US", width: 1120, height: 760, clock: {},
      storage: { "vault.root": vault, "prefs.locale": "en", [key]: "note.md" },
    });
    const editor = "id:document-editor";
    await app.waitFor(editor);
    // A manual clock still advances while animations settle unless paused.
    app.clock!.pause();
    await app.type(editor, "晚安");
    expect(app.value(editor)).toBe("晚安# Note\n");
    if (scenario === "autosave") {
      await app.clock!.runFor(700);
      await app.waitUntil(() => app.shows("Saved"));
    } else {
      await app.clock!.runFor(200);
      expect(app.shows("Saving…")).toBe(false);
      expect(app.shows("Saved")).toBe(false);
      if (scenario === "switch_failed") {
        await app.press("id:sidebar-row-other.md");
        await app.waitUntil(() => app.value(editor) === "# Other\n" ||
          app.texts().some(text => text.includes("os error 13")));
      } else if (scenario === "notification") {
        // The test API emits only the notification. It has no OS default action.
        await app.quitRequest();
        if (!app.quit()) await app.clock!.runFor(100);
      } else {
        await app.window("main").pressClose();
        if (!app.quit()) {
          await app.waitUntil(() => app.quit() || app.texts().some(text => text.includes("os error 13")));
        }
      }
    }
    const active = !app.quit() && app.windowIds().includes("main");
    console.log("MYMD_OBS " + JSON.stringify({
      scenario, quit: app.quit(), windows: app.windowIds(), selected: (await app.storage())[key],
      editor: active ? app.value(editor) : null,
      error: active && app.texts().some(text => text.includes("os error 13")),
    }));
  });
}
