// node sha.mjs <file> <SHA256SUMS.txt>…: the download is the file the release says it is (its SHA-256 listed there)
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";

const [file, ...sums] = process.argv.slice(2);
const name = path.basename(file);
const got = crypto.createHash("sha256").update(fs.readFileSync(file)).digest("hex");
const listed = sums.filter((f) => fs.existsSync(f)).flatMap((f) => fs.readFileSync(f, "utf8").split(/\r?\n/))
  .map((l) => l.trim().match(/^([0-9a-f]{64})\s+\*?(.+)$/i)).filter((m) => m && path.basename(m[2].trim()) === name).map((m) => m[1].toLowerCase());
if (!listed.length) console.log(`::warning::${name} isn't listed in ${sums.map((f) => path.basename(f)).join(", ") || "any SHA256SUMS file"}; not checked`);
else if (!listed.includes(got)) {
  console.log(`::error::${name} doesn't match its SHA-256 in the release (got ${got}, listed ${listed.join(", ")})`);
  process.exit(1);
} else console.log(`${name}: SHA-256 ${got} matches the release`);
console.log(`${name}: ${(fs.statSync(file).size / 2 ** 20).toFixed(1)} MB`);
