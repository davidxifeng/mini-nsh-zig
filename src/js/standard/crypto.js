export const crypto = globalThis.crypto;
export const { createHash, randomUUID, randomInt, randomBytes, randomFill, randomFillSync, getRandomValues } = crypto;
export default { createHash, randomUUID, randomInt, randomBytes, randomFill, randomFillSync, getRandomValues, crypto };
