import { applicationAllowed, haptic } from "nsh:rt";

// NSH checks the grant before the platform. macOS has no per-app
// permission settings page, including when application control is allowed.
export const AppSettings = {
  async available() { return false; },
  async open() {
    if (!applicationAllowed()) {
      throw Object.assign(Error("Application access denied"), {
        code: "ERR_ACCESS_DENIED", permission: "application", resource: "",
      });
    }
    throw Object.assign(Error("Application settings unavailable on this platform"), {
      code: "ERR_FEATURE_UNAVAILABLE_ON_PLATFORM",
    });
  },
};

// Keep these indices in sync with ops.Haptic.
const impacts=["light","medium","heavy","soft","rigid"];
const outcomes=["success","warning","error"];
export const Haptics={
  selection(){ haptic(0); },
  impact(style) {
    const i=impacts.indexOf(style??"medium");
    if (i<0) throw new TypeError("unknown impact style");
    haptic(i+1);
  },
  notification(kind) {
    const i=outcomes.indexOf(kind??"success");
    if (i<0) throw new TypeError("unknown notification kind");
    haptic(i+6);
  }
};
