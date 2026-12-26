// The part of node:crypto the backend uses.
import { pbkdf2 } from "@noble/hashes/pbkdf2.js";
import { scrypt } from "@noble/hashes/scrypt.js";
import { sha256, sha512 } from "@noble/hashes/sha2.js";
import { Buffer } from "buffer";

export const randomBytes = (size: number) => {
  const bytes = Buffer.from(crypto.getRandomValues(new Uint8Array(size)));
  // The browser Buffer predates "base64url".
  const plain = bytes.toString.bind(bytes);
  bytes.toString = ((encoding?: string) =>
    encoding === "base64url" ? plain("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "") : plain(encoding as BufferEncoding)) as typeof bytes.toString;
  return bytes;
};
export const randomUUID = () => crypto.randomUUID();

export function createHash(_algorithm: "sha256") {
  let text = "";
  const hash = {
    update(part: string) { text += part; return hash; },
    digest: (encoding: "hex") => Buffer.from(sha256(new TextEncoder().encode(text))).toString(encoding),
  };
  return hash;
}

// Node's default cost parameters.
export const scryptSync = (password: string, salt: Uint8Array, length: number) =>
  Buffer.from(scrypt(password, salt, { N: 16384, r: 8, p: 1, dkLen: length }));
export const pbkdf2Sync = (password: string, salt: Uint8Array, rounds: number, length: number, _digest: "sha512") =>
  Buffer.from(pbkdf2(sha512, password, salt, { c: rounds, dkLen: length }));
export const timingSafeEqual = (a: Uint8Array, b: Uint8Array) =>
  a.length === b.length && a.reduce((diff, byte, i) => diff | (byte ^ b[i]!), 0) === 0;
