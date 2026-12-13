import { mount, Text } from "nsh";
import { setLocale } from "nsh/i18n";

const options = { hour: "2-digit", minute: "2-digit", hourCycle: "h23" } as const;
const local = new Intl.DateTimeFormat("en", options);
const named = new Intl.DateTimeFormat("en", { ...options, timeZone: local.resolvedOptions().timeZone });
const eastern = new Intl.DateTimeFormat("en", { ...options, timeZone: "america/new_york", timeZoneName: "short" });
const stamp = Date.UTC(2026, 2, 8, 7);
const parts = eastern.formatToParts(stamp);
const winter = Date.UTC(2050, 0, 5, 12);
const summer = Date.UTC(2050, 6, 5, 12);
const date = new Date(Date.UTC(2026, 9, 16, 22, 15));
let errors = 0;
try { new Intl.DateTimeFormat("en", { timeZone: "Never/There" }); }
catch (e) { if (e instanceof RangeError) errors++; }
try { new Intl.DateTimeFormat("en", { dateStyle: "full", year: "numeric" }); }
catch (e) { if (e instanceof TypeError) errors++; }
setLocale("fa");
const checked = [
  errors === 2,
  [0, winter, summer].every(ms => named.format(ms) === local.format(ms)),
  Intl.supportedValuesOf("timeZone").join() === "America/New_York,Asia/Tokyo",
  eastern.format(stamp-1) === "01:59 EST",
  eastern.format(stamp) === "03:00 EDT",
  parts.map(p=>p.value).join("") === eastern.format(stamp),
  eastern.format(winter) === "07:00 EST",
  eastern.format(summer) === "08:00 EDT",
  date.toLocaleDateString("en-US", { timeZone:"Asia/Tokyo" }) === "10/17/2026",
  date.toLocaleTimeString("en", { ...options, timeZone:"−05:30" }) === "16:45",
  date.toLocaleDateString(undefined, { timeZone:"UTC", month:"long" }) === "اکتبر",
  date.toLocaleDateString("zh-CN", { timeZone:"UTC", month:"long" }) === "十月",
  new Date(NaN).toLocaleString() === "Invalid Date"
];
mount(()=><Text>{checked.map((ok,i)=>ok?"":String(i)).filter(Boolean).join(",") || "All dates passed"}</Text>);
