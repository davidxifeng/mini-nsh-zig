import { cryptoApi } from "nsh:rt";
const api = cryptoApi();
export const { crypto, webcrypto, createHash, createHmac, randomUUID, randomInt, randomBytes, randomFill, randomFillSync,
  getRandomValues, Md5, Sha1, Sha256, Sha384, Sha512, Crc32, Crc32c } = api;
export default api;
