import { applicationAllowed, haptic, element, prop } from "nsh:rt";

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

// The desktop has no system tab bar or software keyboard accessory.
export const isAvailable=false;
export function InputAccessoryView(props) { return null; }
export function TabBar(props) {
  const view=element("view");
  if ("testID" in props) prop(view,"testID",props.testID);
  prop(view,"style",{display:"none"});
  return view;
}

// An icon is data. Read each JSX getter once without allocating a host view.
export function Icon(props) {
  const {svg,symbol}=props??{};
  const icon={};
  if (typeof svg==="string") icon.svg=svg;
  if (typeof symbol==="string") icon.symbol=symbol;
  return icon;
}

// No Android back source on macOS. Validate before returning the remover,
// without retaining listeners that can never run.
function removeBackListener() {}
export const BackHandler={
  on(event,listener) {
    if (event!=="press" && event!=="progress") throw new TypeError("unknown back event");
    if (typeof listener!=="function") throw new TypeError("expected a back listener");
    return removeBackListener;
  },
  exitApp() {}
};
