
import { webcrypto, crypto as api } from "crypto";
import { mount, Text, signal } from "nsh";
const status = signal("waiting");
function check(ok: boolean, what: string) { if (!ok) throw Error(what); }
async function run() {
  check(api === crypto && webcrypto === crypto && crypto instanceof Crypto, "crypto global");
  const subtle = webcrypto.subtle;
  check(subtle instanceof SubtleCrypto, "subtle global");
  const view = new Uint8Array([255,97,98,99,255]).subarray(1,4);
  const digest = await subtle.digest("SHA-256", view);
  check(Buffer.from(digest).toString("hex") === "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "view bounds");
  const secret = new Uint8Array([0,107,101,121,0]).subarray(1,4);
  const hmac = {name:"HMAC", hash:"SHA-256"};
  const key = await subtle.importKey("raw", secret, hmac, true, ["sign","verify"]);
  secret.fill(0);
  check(key instanceof CryptoKey && key.type === "secret" && key.algorithm.name === "HMAC", "key type");
  const sig = await subtle.sign("HMAC", key, view);
  check(Buffer.from(sig).toString("base64") === "nBluMtwBdfhvSxy4konWYZ3mvuaZ5MN45oMJ7Zehpqs=", "sign");
  check(await subtle.verify("HMAC", key, sig, view), "verify");
  new Uint8Array(sig)[0] ^= 1;
  check(!await subtle.verify("HMAC", key, sig, view), "reject mismatch");
  check(Buffer.from(await subtle.exportKey("raw",key)).toString() === "key", "raw export");
  const privateKey = await subtle.generateKey({...hmac, length: 256}, false, ["sign"]);
  const invalid = await Promise.allSettled([
    subtle.exportKey("raw", privateKey), subtle.verify("HMAC", privateKey, sig, view),
    subtle.digest("unknown", view),
  ]);
  check(invalid.every(r => r.status === "rejected"), "invalid operations");
  status.set("webcrypto passed");
}
run().catch(e => { console.log(String(e)); status.set("failed " + String(e)); });
mount(() => <Text>{status()}</Text>);
