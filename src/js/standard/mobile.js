import { applicationAllowed } from "nsh:rt";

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
