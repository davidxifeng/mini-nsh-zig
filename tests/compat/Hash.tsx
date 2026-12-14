
import api, { createHash, createHmac, Md5, Sha1, Sha256, Sha384, Sha512, Crc32, Crc32c } from "crypto";
import { mount, Text } from "nsh";
function check(ok: boolean, label: string) { if (!ok) throw Error(label); }
const digest = [
  "900150983cd24fb0d6963f7d28e17f72",
  "a9993e364706816aba3e25717850c26c9cd0d89d",
  "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7",
  "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
];
const mac = [
  "0v6YBj+HawMZOvtJtJeVkQ==",
  "T9CyFSdu8S8rPkyOysKBFJi2Vvw=",
  "nBluMtwBdfhvSxy4konWYZ3mvuaZ5MN45oMJ7Zehpqs=",
  "MN25yPNHz/v7ROUZ2BTwdM9AR6Vdb1YzJPHGozkg5e37KjS6xgvcls0zqVYj19Y4",
  "OSaiB8jEKwxBeSy9PhoaqvX3olcE9i38k5xJh9184GAAnFuxwkRzVbMhbxC1N+mvp7ZKTlORsNYxFy0Hk54Ieg==",
];
const constructors = [Md5, Sha1, Sha256, Sha384, Sha512];
for (const [i, name] of ["MD-5", "SHA-1", "sha256", "sha384", "SHA-512"].entries()) {
  const Hash = constructors[i];
  const data = Buffer.from("_bc_").subarray(1, 3);
  const state = createHash(name);
  check(state.update("a") === state && state.update(data).digest("hex") === digest[i], name);
  check(new Hash().update("abc").digest().toString("hex") === digest[i], "class " + name);
  if (!i) continue; // The reference Rust provider panics on HMAC-MD5.
  const key = Buffer.from(".key.").subarray(1, 4);
  const h = createHmac(name, key);
  key.fill(0);
  check(h.update("a").update(data).digest("base64") === mac[i], "key view " + name);
  check(new Hash("key").update("abc").digest("base64") === mac[i], "keyed " + name);
  let rejected = false;
  try { h.digest(); } catch { rejected = true; }
  check(rejected, "duplicate finalization");
}
check(api.Sha256 === Sha256 && api.createHmac === createHmac, "module bindings");
for (const [i, Crc] of [Crc32, Crc32c].entries()) {
  const crc = new Crc();
  crc.update("1234");
  check(crc.digest() === crc.digest(), "snapshot");
  check(crc.update("56789").digest() === [0xcbf43926, 0xe3069283][i], "crc " + i);
}
mount(() => <Text>hash passed</Text>);
