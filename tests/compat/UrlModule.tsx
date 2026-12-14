import {mount, Text} from "nsh";
import url, {domainToASCII, domainToUnicode, URL as Url, URLSearchParams as Params} from "url";

function check(ok: boolean, label: string) {
  if (!ok) throw new Error(label);
}
check(Url === globalThis.URL && url.URLSearchParams === globalThis.URLSearchParams, "global constructors");
const u = new Url("https://us:p@xn--bcher-kva.de:1234/res?q=1#frag");
check(u.searchParams instanceof Params && u.searchParams.get("q") === "1", "params brand");
check(domainToASCII("bücher.de") === u.hostname && domainToUnicode(u.hostname) === "bücher.de", "IDNA");
check(domainToASCII("bad host") === "" && domainToUnicode("xn--iñvalid.com") === "", "invalid domain");
check(url.format(u, {auth:false, search:false}) === "https://xn--bcher-kva.de:1234/res#frag", "format flags");
check(url.format(new Url("https://xn--bcher-kva.de/#a"), {unicode:true,fragment:false}) === "https://bücher.de/", "unicode");
const options = url.urlToHttpOptions(u) as Record<string, string>;
check(options.path === "/res?q=1" && options.hash === "frag" && options.port === "1234" &&
      options.auth === "us:p" && options.href === u.href, "http options");
const file = url.pathToFileURL("/tmp/foo %20ä#?");
check(file instanceof Url && file.href === "file:///tmp/foo%20%2520%C3%A4%23%3F", "file url");
check(url.fileURLToPath(file) === "/tmp/foo%20%2520%C3%A4%23%3F", "escaped path");
let rejected = false;
try { url.pathToFileURL("relative"); } catch (e) { rejected = e instanceof TypeError; }
check(rejected, "absolute path required");
mount(() => <Text>URL utilities passed</Text>);
