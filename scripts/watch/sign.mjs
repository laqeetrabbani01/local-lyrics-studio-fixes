#!/usr/bin/env node
// Signs a patches file so installed apps take it: node sign.mjs <patches.json> <out.json>, the key in $SIGNING_KEY.
// The key as pasted into a GitHub secret can have lost its line breaks: only its base64 part counts. The result is
// checked with the public key the apps trust before it's written.
import fs from "node:fs";
import crypto from "node:crypto";

const TRUSTED = process.env.LLS_PATCHES_PUBKEY || `-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEA0LZdKaxW2hPWx8fBHoCS56W5SLDIbOvaPEyAWltG6Qw=
-----END PUBLIC KEY-----`;
const [src, out] = process.argv.slice(2);
const text = String(process.env.SIGNING_KEY || "");
const body = (/-----BEGIN [A-Z ]*PRIVATE KEY-----([\s\S]*?)-----END [A-Z ]*PRIVATE KEY-----/.exec(text)?.[1] ?? text).replace(/[^A-Za-z0-9+/=]/g, "");
let key;
try {
  key = crypto.createPrivateKey({ key: Buffer.from(body, "base64"), format: "der", type: "pkcs8" });
} catch {
  console.error("::error::LLS_SIGNING_KEY isn't a readable private key");
  process.exit(1);
}
const payload = fs.readFileSync(src, "utf8");
const def = JSON.parse(payload);
if (def.format !== 1 || !(def.version > 0) || !Array.isArray(def.patches) || !def.patches.length) throw new Error("not a patches file");
const sig = crypto.sign(null, Buffer.from(payload, "utf8"), key);
if (!crypto.verify(null, Buffer.from(payload, "utf8"), TRUSTED, sig)) {
  console.error("::error::LLS_SIGNING_KEY isn't the key the apps trust");
  process.exit(1);
}
fs.writeFileSync(out, JSON.stringify({ payload, sig: sig.toString("base64") }) + "\n");
console.log(`signed patch set ${def.version} (${def.patches.length} patches, for app ${def.minApp} and up)`);
