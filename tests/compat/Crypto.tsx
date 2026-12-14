import { createHmac, createHash, randomUUID } from "crypto";
import { createText, insert } from "nsh";

function check(value: unknown, label: string) {
  if (!value) throw Error(label);
}
function throws(fn: () => unknown) {
  try { fn(); } catch (e) { return e instanceof TypeError; }
  return false;
}
check(createHmac("md5","key").update("abc").digest("base64") === "0v6YBj+HawMZOvtJtJeVkQ==", "HMAC-MD5");
const state = createHash("sha256").update("a").update("6263", "hex");
check(state.digest("hex") === "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "chunked hash");
check(throws(() => state.digest()) && throws(() => state.update("late")), "finalized");
check(throws(() => createHash("unknown")), "unknown hash");
const data = new Uint8Array([1, 0, 128, 255, 2]);
const slice = createHash("SHA-256").update(data.subarray(1, 4));
data.fill(0);
const digest = slice.digest();
check(Buffer.isBuffer(digest) && digest.toString("hex") === "5240672d7b51756b829ad0ef8d9468b7a078afa2f410484fd3892dab47becb72", "slice");
check(createHash("sha256").digest("base64") === "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=", "empty");
const uuid = randomUUID();
check(/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(uuid) && randomUUID() !== uuid, "uuid");
createHash("sha256").update("abandoned");
insert(1, createText("crypto passed"));
