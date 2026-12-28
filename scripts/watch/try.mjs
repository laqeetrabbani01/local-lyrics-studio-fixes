#!/usr/bin/env node
// Do the lyrics still go into this Spotify, with what everyone has? Tries the app's own patcher (from the public
// version's source) on a copy of the installed Spotify: first with the patches the app came with, then with the
// published fix file, as the app itself does. Also says when it got worse than before (updates/watch-baseline.json):
// an extra that stopped fitting, or something in Spotify's page the add-on looks for that's gone.
//
//   node try.mjs <app source folder> <Spotify folder> [patches.json]     (patches.json: only that one, a fix to test)
//
// Exit code 0 = fine, 1 = something needs a fix, 2 = couldn't look.
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import { spawnSync } from "node:child_process";

const [src, spotify, fix] = process.argv.slice(2);
const read = (p) => JSON.parse(fs.readFileSync(p, "utf8"));
const vnum = (v) => String(v).split(".").reduce((n, x) => n * 1000 + (parseInt(x, 10) || 0), 0);
const bundledPath = path.join(src, "app/server/data/patches.json");
const bundled = fs.readFileSync(bundledPath, "utf8");
const app = read(path.join(src, "app/package.json")).version;
const osName = process.platform === "darwin" ? "mac" : "windows";

const sets = [];
if (fix) sets.push(["the fix", fs.readFileSync(fix, "utf8")]);
else {
  sets.push(["the app's own patches", bundled]);
  const published = JSON.parse(read("updates/patches.signed.json").payload);
  if (published.version > JSON.parse(bundled).version && vnum(app) >= vnum(published.minApp || "0")) sets.push(["the published fix", JSON.stringify(published)]);
}

let got = null;
for (const [name, text] of sets) {
  fs.writeFileSync(bundledPath, text);
  const copy = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "spotify-copy-")), path.basename(spotify));
  fs.cpSync(spotify, copy, { recursive: true, verbatimSymlinks: true });
  const r = spawnSync(process.execPath, [path.join(src, "app/tools/try-spotify.mjs"), copy, name], { encoding: "utf8" });
  let out = null;
  try { out = JSON.parse(r.stdout.trim().split("\n").pop()); } catch { console.error(r.stderr); }
  if (!out || out.error) {
    console.log(`::error::Couldn't look at Spotify with ${name}: ${out?.error || "no answer"}`);
    process.exit(2);
  }
  got = { name, version: JSON.parse(text).version, ...out };
  if (out.ok) break;
}
fs.writeFileSync(bundledPath, bundled);

const base = fs.existsSync("updates/watch-baseline.json") ? read("updates/watch-baseline.json")[osName] : null;
const skipped = Object.entries(got.patches).filter(([, s]) => s === "skipped").map(([id]) => id);
const broken = Object.entries(got.patches).filter(([, s]) => s === "broken" || s === "unknown").map(([id]) => id);
const worse = base ? { extras: skipped.filter((x) => !base.skipped.includes(x)), missing: (got.missing || []).filter((x) => !base.missing.includes(x)) } : { extras: [], missing: [] };
const problems = [
  !got.ok && `lyrics don't go in (${broken.length ? "patches " + broken.join(", ") : got.installError || "bad code: " + (got.badJs || []).join(", ")})`,
  worse.extras.length && `extras that stopped fitting: ${worse.extras.join(", ")}`,
  worse.missing.length && `gone from Spotify's page: ${worse.missing.join(", ")}`,
].filter(Boolean);
const text = `${osName}: Spotify ${process.env.SPOTIFY_VERSION || "?"}, Local Lyrics ${app}, ${got.name} (set ${got.version}): ${problems.length ? problems.join("; ") : "fine"}`;
console.log(`${problems.length ? "::error::" : ""}${text}`);
console.log("baseline " + JSON.stringify({ [osName]: { skipped, missing: got.missing || [] } }));
if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, `### ${text}\n`);
process.exit(problems.length ? 1 : 0);
