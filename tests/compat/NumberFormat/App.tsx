import { mount, Text } from "nsh";
const fmt = new Intl.NumberFormat(["fr", "de"], { maximumFractionDigits: 2 });
let invalid = 0;
try { new Intl.NumberFormat("en",{ minimumFractionDigits: 4, maximumFractionDigits: 1 }); }
catch (e) { if (e instanceof RangeError) invalid++; }
const checks = [
  invalid === 1 && Object.keys(fmt).length <= 1,
  fmt.format(1.005) === "1,01",
  fmt.formatToParts(1234.5).map(p=>p.type).join() === "integer,group,integer,decimal,fraction",
  (12345678901234567890n).toLocaleString("en") === "12,345,678,901,234,567,890",
  (12345678).toLocaleString("hi") === "1,23,45,678",
  (1234.5).toLocaleString("fa-u-nu-latn") === "1,234.5",
  (1234.5).toLocaleString("fa") === "۱٬۲۳۴٫۵",
  (1234.5).toLocaleString("en-US",{style:"currency",currency:"HUF"}) === "HUF\u00a01,235",
  new Intl.ListFormat("en").format(["a","b","c"]) === "a, b, and c",
  Intl.NumberFormat.supportedLocalesOf(["de","de","fr","en"]).join() === "de,en",
  (12).toLocaleString("zh-u-nu-hanidec") === "一二",
  new Intl.NumberFormat("en",{style:"percent",maximumFractionDigits:1}).format(0.1245) === "12.5%"
];
mount(()=><Text>{checks.map(x=>Number(x)).join("")}</Text>);
