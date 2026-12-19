#!/usr/bin/env node
// The Spotify half of the installed-app test (.github/workflows/installed-spotify.yml): drives the running app's
// Settings › Spotify page through its local server, the same calls the page makes, and checks Spotify's files on disk
// after each one. Spotify itself is installed / started / quit by spotify-mac.sh / spotify-windows.ps1; the app by
// app.sh; `node smoke.mjs health` finds the app's port first.
//
// No dependencies: Node 22 (fetch, WebSocket, zlib.crc32).
//
//   node spotify.mjs pristine [--expect-version V]     Spotify as installed: kept (files + SHA-256) to compare against;
//                                                       the app sees it (status: stock, version, patches fit)
//   node spotify.mjs turn-on [--label X]                "Turn on lyrics" (or "Put lyrics back" when the page shows it):
//                                                       POST /api/spotify/install, the job, then every file checked
//   node spotify.mjs verify-patched --label X           the files and status say patched (after Spotify ran, a heal…)
//   node spotify.mjs update --as pristine|unpacked      a pretend Spotify update: Spotify's own files back as installed
//                                                       (unpacked: its xpui.spa as an unpacked xpui/ folder instead)
//   node spotify.mjs wait-healed --timeout 150 [--expect yes|no|plain]
//                                                       the app puts lyrics back by itself (the 60 s file watcher)
//   node spotify.mjs heal                               the half-hourly check (POST /api/spotify/heal), then checked
//   node spotify.mjs undo                               "Undo": POST /api/spotify/uninstall; Spotify's files are
//                                                       byte for byte what was installed
//   node spotify.mjs cdp --port 9222 --wait 20 --label X  (while Spotify runs) what its window loaded, if it lets us see
//   node spotify.mjs spotify-log --label X <files…>     Spotify's own log / stderr: errors about the patch or add-on
//   node spotify.mjs fake --dir D [--from dump] [--version V]
//                                                       a pretend Spotify install for a local run (spotify-local.sh)
//
// Results go to $SMOKE_OUT/results.jsonl like smoke.mjs (its `summary` prints the table). Spotify is found the way
// the app finds it (or $LLS_SPOTIFY_LAYOUT, as the app's own tests do). The app's data: $LLS_HOME or
// ~/.local-lyrics-studio.
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import zlib from "node:zlib";
import crypto from "node:crypto";

const OUT = path.resolve(process.env.SMOKE_OUT || "smoke-out");
fs.mkdirSync(OUT, { recursive: true });
const HOME = process.env.LLS_HOME || path.join(os.homedir(), ".local-lyrics-studio");
const RESULTS = path.join(OUT, "results.jsonl");
const STATE = path.join(OUT, "spotify-state.json");
const PRISTINE = path.join(OUT, "spotify-pristine");
const BLOCKED = path.join(OUT, "spotify-blocked");

const [cmd, ...rest] = process.argv.slice(2);
const args = { _: [] };
for (let i = 0; i < rest.length; i++) {
  if (!rest[i].startsWith("--")) {
    args._.push(rest[i]);
    continue;
  }
  const k = rest[i].slice(2);
  args[k] = rest[i + 1] !== undefined && !rest[i + 1].startsWith("--") ? rest[++i] : "true";
}
const PHASE = args.phase || process.env.SMOKE_PHASE || `spotify ${cmd}`;

// ---------------------------------------------------------------- results (the same rows as smoke.mjs)
let failed = 0;
function record(ok, check, detail = "") {
  const row = { phase: PHASE, check, ok: ok === null ? "skip" : ok ? "ok" : "FAIL", detail: String(detail).replace(/\s+/g, " ").slice(0, 300), at: new Date().toISOString() };
  fs.appendFileSync(RESULTS, JSON.stringify(row) + "\n");
  console.log(`${row.ok.padEnd(4)}  [${PHASE}] ${check}${row.detail ? "  — " + row.detail : ""}`);
  if (ok === false) failed++;
  return ok;
}
class Stop extends Error {}
function must(ok, check, detail) {
  if (!record(ok, check, detail)) throw new Stop(check);
}
// something to look at that isn't a failure of the app (a limit of the test computer, a known gap)
function finding(check, detail) {
  record(null, `FINDING: ${check}`, detail);
  if (process.env.GITHUB_ACTIONS) console.log(`::warning title=${check.replace(/[:,\n]/g, " ")}::${String(detail).replace(/\n/g, " ")}`);
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const exists = (p) => {
  try {
    fs.statSync(p);
    return true;
  } catch {
    return false;
  }
};
const readJson = (p) => {
  try {
    return JSON.parse(fs.readFileSync(p, "utf8"));
  } catch {
    return null;
  }
};
const state = () => readJson(STATE) || {};
const saveState = (s) => fs.writeFileSync(STATE, JSON.stringify(s, null, 2));
const sha256 = (buf) => crypto.createHash("sha256").update(buf).digest("hex");

// ---------------------------------------------------------------- where Spotify is (as the app's patcher.js finds it)
function layout() {
  if (process.env.LLS_SPOTIFY_LAYOUT) return JSON.parse(process.env.LLS_SPOTIFY_LAYOUT);
  const home = os.homedir();
  if (process.platform === "darwin") {
    for (const app of ["/Applications/Spotify.app", path.join(home, "Applications/Spotify.app")]) {
      if (exists(path.join(app, "Contents/Resources/Apps")))
        return { platform: "darwin", app, appsDir: path.join(app, "Contents/Resources/Apps"),
          snapshotDir: path.join(app, "Contents/Frameworks/Chromium Embedded Framework.framework/Resources") };
    }
    return null;
  }
  if (process.platform === "win32") {
    const base = path.join(process.env.APPDATA || path.join(home, "AppData/Roaming"), "Spotify");
    return exists(path.join(base, "Apps")) ? { platform: "win32", app: base, appsDir: path.join(base, "Apps"), snapshotDir: base } : null;
  }
  for (const base of ["/opt/spotify", "/usr/share/spotify", "/usr/lib/spotify"])
    if (exists(path.join(base, "Apps"))) return { platform: "linux", app: base, appsDir: path.join(base, "Apps"), snapshotDir: base };
  return null;
}

/** every file under dir: {relative path (with /): sha256} */
function hashTree(dir) {
  const out = {};
  const walk = (d, rel) => {
    for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, e.name);
      const r = rel ? `${rel}/${e.name}` : e.name;
      if (e.isDirectory()) walk(p, r);
      else if (e.isFile()) out[r] = sha256(fs.readFileSync(p));
    }
  };
  if (exists(dir)) walk(dir, "");
  return out;
}
function snapshotHashes(lay) {
  const out = {};
  try {
    for (const f of fs.readdirSync(lay.snapshotDir)) if (/^v8_context_snapshot.*\.bin$/.test(f)) out[f] = sha256(fs.readFileSync(path.join(lay.snapshotDir, f)));
  } catch { /* none */ }
  return out;
}
function diffTrees(want, got) {
  const missing = Object.keys(want).filter((k) => !(k in got));
  const extra = Object.keys(got).filter((k) => !(k in want));
  const changed = Object.keys(want).filter((k) => k in got && got[k] !== want[k]);
  return { missing, extra, changed, same: !missing.length && !extra.length && !changed.length };
}
const listDiff = (d) => [d.missing.length && `missing ${d.missing.slice(0, 4).join(", ")}`, d.extra.length && `extra ${d.extra.slice(0, 4).join(", ")}`,
  d.changed.length && `changed ${d.changed.slice(0, 4).join(", ")}`].filter(Boolean).join("; ");

// ---------------------------------------------------------------- zip (Spotify's .spa files), no dependencies
export function unzip(buf) {
  let eocd = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65557); i--) if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  if (eocd < 0) throw new Error("not a zip file");
  const count = buf.readUInt16LE(eocd + 10);
  let at = buf.readUInt32LE(eocd + 16);
  const files = {};
  for (let n = 0; n < count; n++) {
    if (buf.readUInt32LE(at) !== 0x02014b50) throw new Error("bad zip directory");
    const method = buf.readUInt16LE(at + 10);
    const csize = buf.readUInt32LE(at + 20);
    const nlen = buf.readUInt16LE(at + 28), xlen = buf.readUInt16LE(at + 30), clen = buf.readUInt16LE(at + 32);
    const local = buf.readUInt32LE(at + 42);
    const name = buf.toString("utf8", at + 46, at + 46 + nlen);
    at += 46 + nlen + xlen + clen;
    const start = local + 30 + buf.readUInt16LE(local + 26) + buf.readUInt16LE(local + 28);
    const data = buf.subarray(start, start + csize);
    if (name.endsWith("/")) continue;
    files[name] = method === 0 ? Buffer.from(data) : method === 8 ? zlib.inflateRawSync(data) : null;
    if (!files[name]) throw new Error(`${name}: zip method ${method}`);
  }
  return files;
}
export function zip(files) {
  const locals = [], centrals = [];
  let off = 0;
  for (const [name, content] of Object.entries(files)) {
    const data = Buffer.from(content);
    const n = Buffer.from(name);
    const crc = zlib.crc32(data);
    const lh = Buffer.alloc(30);
    lh.writeUInt32LE(0x04034b50, 0); lh.writeUInt16LE(20, 4); lh.writeUInt32LE(crc, 14);
    lh.writeUInt32LE(data.length, 18); lh.writeUInt32LE(data.length, 22); lh.writeUInt16LE(n.length, 26);
    const ch = Buffer.alloc(46);
    ch.writeUInt32LE(0x02014b50, 0); ch.writeUInt16LE(20, 4); ch.writeUInt16LE(20, 6); ch.writeUInt32LE(crc, 16);
    ch.writeUInt32LE(data.length, 20); ch.writeUInt32LE(data.length, 24); ch.writeUInt16LE(n.length, 28); ch.writeUInt32LE(off, 42);
    locals.push(lh, n, data);
    centrals.push(ch, n);
    off += 30 + n.length + data.length;
  }
  const cd = Buffer.concat(centrals);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(Object.keys(files).length, 8); end.writeUInt16LE(Object.keys(files).length, 10);
  end.writeUInt32LE(cd.length, 12); end.writeUInt32LE(off, 16);
  return Buffer.concat([...locals, cd, end]);
}
function unzipTo(spa, dir) {
  for (const [name, data] of Object.entries(unzip(fs.readFileSync(spa)))) {
    const rel = name.replace(/\\/g, "/").replace(/^\/+/, "");
    if (!rel || rel.split("/").includes("..")) continue;
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), data);
  }
}

// ---------------------------------------------------------------- the app's server
let BASE = null;
function base() {
  if (BASE) return BASE;
  const p = args.port || process.env.SMOKE_PORT || (exists(path.join(OUT, "port")) ? fs.readFileSync(path.join(OUT, "port"), "utf8").trim() : "");
  if (!p) throw new Error("No port: run `node smoke.mjs health` first (or pass --port)");
  return (BASE = `http://127.0.0.1:${p}`);
}
async function call(method, route, body, { timeout = 60_000 } = {}) {
  const headers = {};
  let data;
  if (body !== undefined) {
    headers["content-type"] = "application/json";
    data = JSON.stringify(body);
  }
  const res = await fetch(base() + route, { method, headers, body: data, signal: AbortSignal.timeout(timeout) });
  const text = await res.text();
  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch { /* not JSON */ }
  if (!res.ok) throw Object.assign(new Error(`${method} ${route} → ${res.status}: ${(json?.detail || json?.error || text).slice(0, 200)}`), { status: res.status, json });
  return json;
}
const spotifyStatus = () => call("GET", "/api/spotify/status", undefined, { timeout: 60_000 });
async function job(route, body, timeoutS = 300) {
  const j = await call("POST", route, body);
  const until = Date.now() + timeoutS * 1000;
  let now = j;
  while ((now.status === "queued" || now.status === "running") && Date.now() < until) {
    await sleep(1000);
    now = await call("GET", `/api/jobs/${j.id}`);
  }
  return now;
}

// ---------------------------------------------------------------- the checks
const EXT_FILE = "local-lyrics-studio.js";
const MARKER = ".local-lyrics-studio.json";
const EXT_TAG = `<script defer="defer" src="/${EXT_FILE}"></script>`;
const MODULES_SRC = 'src="/xpui-modules.js"';
const BAR = "dwp-now-playing-bar.js";
const patchSummary = (ps) => Object.entries((ps || []).reduce((a, p) => ((a[p.state] = (a[p.state] || 0) + 1), a), {})).map(([k, v]) => `${v} ${k}`).join(", ");
const sameVersion = (a, b) => !!a && !!b && (a === b || a.startsWith(b + ".") || b.startsWith(a + "."));

/** Spotify's files and the app's status say the lyrics are in (and nothing else of Spotify's was touched). */
async function verifyPatched(label) {
  const st = state();
  const lay = layout();
  must(!!lay, `${label}: Spotify found`, lay?.appsDir || "not installed");
  const apps = lay.appsDir;
  const xpui = path.join(apps, "xpui");
  const s = await spotifyStatus();
  fs.writeFileSync(path.join(OUT, `spotify-status-${label.replace(/\W+/g, "-")}.json`), JSON.stringify(s, null, 2));
  record(s.mode === "patched", `${label}: status says patched`, `mode ${s.mode}${s.notes?.length ? ` (${s.notes.join(" ")})` : ""}`);
  record(s.extension?.installed === true && s.needsApply === false && s.setupDone === true, `${label}: add-on in, nothing to apply`,
    `extension ${s.extension?.installed}, needsApply ${s.needsApply}, setupDone ${s.setupDone}, ${s.extension?.songs} songs`);
  record((s.patches || []).length > 0 && s.patches.every((p) => p.state === "applied" || p.state === "skipped"), `${label}: every patch applied`,
    `${patchSummary(s.patches)}${s.patches?.some((p) => p.state === "skipped") ? ` (skipped, optional: ${s.patches.filter((p) => p.state === "skipped").map((p) => p.id).join(",")})` : ""}; set ${s.updates?.activeSet?.version} (${s.updates?.activeSet?.source})`);
  record(!!s.spotifyVersion && (!st.version || sameVersion(s.spotifyVersion, st.version)), `${label}: Spotify's version detected`, `${s.spotifyVersion}${st.version ? ` (installed: ${st.version})` : ""}`);
  if (s.writeError) record(false, `${label}: no write error`, s.writeError);
  // on disk
  record(!exists(path.join(apps, "xpui.spa")), `${label}: xpui.spa replaced by the patched folder`, exists(path.join(apps, "xpui.spa")) ? "xpui.spa still there" : "");
  const index = exists(path.join(xpui, "index.html")) ? fs.readFileSync(path.join(xpui, "index.html"), "utf8") : "";
  must(!!index, `${label}: xpui/index.html`, path.join(xpui, "index.html"));
  const extAt = index.indexOf(EXT_TAG), modAt = index.indexOf(MODULES_SRC), snapAt = index.indexOf('src="/xpui-snapshot.js"');
  record(extAt >= 0 && (snapAt < 0 || (modAt >= 0 && extAt < snapAt && modAt < snapAt)), `${label}: index.html loads the add-on (and the code copied out of the snapshot)`,
    `add-on at ${extAt}, xpui-modules at ${modAt}, xpui-snapshot at ${snapAt}`);
  const ext = exists(path.join(xpui, EXT_FILE)) ? fs.readFileSync(path.join(xpui, EXT_FILE), "utf8") : "";
  record(ext.includes("localLyricsStudio") && ext.includes("window.__localLyrics") && !ext.includes("/*__LYRICS__*/"), `${label}: add-on file ${EXT_FILE}`,
    ext ? `${(ext.length / 1024).toFixed(0)} KB, built` : "missing");
  const token = (() => {
    try {
      return fs.readFileSync(path.join(HOME, "bridge-token"), "utf8").trim();
    } catch {
      return "";
    }
  })();
  if (token) record(ext.includes(JSON.stringify(token)), `${label}: add-on has this app's bridge token`, "");
  const modulesFile = exists(path.join(xpui, "xpui-modules.js")) ? "xpui-modules.js" : "xpui.js";
  const modules = exists(path.join(xpui, modulesFile)) ? fs.readFileSync(path.join(xpui, modulesFile), "utf8") : "";
  const nMod = (modules.match(/window\.__localLyrics/g) || []).length;
  record(nMod >= 3, `${label}: patch markers in ${modulesFile}`, `${nMod}× window.__localLyrics, ${(modules.length / 1e6).toFixed(1)} MB`);
  const bar = exists(path.join(xpui, BAR)) ? fs.readFileSync(path.join(xpui, BAR), "utf8") : null;
  const nBar = bar == null ? 0 : (bar.match(/window\.__localLyrics/g) || []).length;
  record(nBar >= 1, `${label}: patch markers in ${BAR}`, bar == null ? "file missing" : `${nBar}× window.__localLyrics`);
  const marker = readJson(path.join(xpui, MARKER));
  record(marker?.by === "Local Lyrics" && sameVersion(marker.spotifyVersion, s.spotifyVersion || "") && (!st.appVersion || marker.appVersion === st.appVersion),
    `${label}: marker ${MARKER}`, marker ? `Spotify ${marker.spotifyVersion}, app ${marker.appVersion}, fromSpa ${marker.fromSpa}, patch set ${marker.patchSet} (${marker.patchSource})` : "missing");
  // the backup Undo needs: Spotify's original xpui.spa of this version, and only that version's
  const bdir = path.join(HOME, "spotify-backups");
  const kept = exists(bdir) ? fs.readdirSync(bdir) : [];
  const vb = marker && path.join(bdir, `spotify-${marker.spotifyVersion}`);
  if (st.tree?.["xpui.spa"]) {
    const b = vb && path.join(vb, "xpui.spa");
    const same = b && exists(b) && sha256(fs.readFileSync(b)) === st.tree["xpui.spa"];
    record(!!same, `${label}: backup of Spotify's original xpui.spa kept`, b ? `${b}${exists(b) ? (same ? " (same bytes as installed)" : " (DIFFERENT bytes)") : " missing"}` : "no marker");
    if (st.tree["login.spa"]) record(exists(path.join(vb, "login.spa")), `${label}: backup of login.spa kept`, "");
  } else if (marker && !marker.fromSpa) {
    record(exists(path.join(vb, "originals")), `${label}: copies of the files patched in place kept`, vb);
  }
  record(kept.length === 1, `${label}: one backup kept (older Spotify versions' pruned)`, kept.join(", ") || "none");
  // Spotify's other files: the snapshot only read, never changed
  if (st.snapshots) {
    const d = diffTrees(st.snapshots, snapshotHashes(lay));
    record(d.same, `${label}: Spotify's V8 snapshot untouched`, d.same ? Object.keys(st.snapshots).join(", ") : listDiff(d));
  }
  return s;
}

/** the Spotify page's main button: "Turn on lyrics" (stock) or "Put lyrics back" (updated) */
async function pressTurnOn(label) {
  const before = await spotifyStatus();
  const button = before.mode === "updated" ? "Put lyrics back" : "Turn on lyrics";
  const t0 = Date.now();
  const j = await job("/api/spotify/install", { restart: false });
  const secs = ((Date.now() - t0) / 1000).toFixed(1);
  fs.writeFileSync(path.join(OUT, `spotify-install-${label.replace(/\W+/g, "-")}.json`), JSON.stringify(j, null, 2));
  if (j.status !== "done" && j.code === "permission" && layout()?.platform === "darwin") {
    fs.writeFileSync(BLOCKED, j.error || "permission");
    finding("macOS App Management blocked Local Lyrics from changing Spotify on this runner",
      `"${button}" → ${j.error} The rest of the Spotify checks can't run here unless the runner allows it.`);
    return { blocked: true };
  }
  must(j.status === "done" && j.result?.ok, `"${button}" (POST /api/spotify/install)`, j.status === "done" ? `${secs} s: ${String(j.result?.log || "").split("\n").join(" / ")}` : `${j.status} after ${secs} s: ${j.error || j.message} (code ${j.code || "-"})`);
  record(j.result.restarted === false || layout()?.platform === "win32", "Spotify not restarted (it wasn't running)", `restarted ${j.result.restarted}`);
  return { blocked: false };
}

// ---------------------------------------------------------------- commands
const commands = {
  async pristine() {
    const lay = layout();
    must(!!lay, "Spotify installed where the app looks", lay ? lay.appsDir : "not found");
    const names = fs.readdirSync(lay.appsDir);
    const spa = names.includes("xpui.spa"), dir = exists(path.join(lay.appsDir, "xpui", "index.html"));
    record(spa || dir, "Spotify's interface files", `Apps: ${names.join(", ")}`);
    if (dir && !spa)
      finding("Spotify ships an unpacked xpui/ folder here (no xpui.spa)",
        "spotifyFilesBack() only looks for xpui.spa, so the 1-minute watcher won't notice this Spotify's updates; only the half-hourly heal will.");
    if (dir && spa) finding("Spotify ships both xpui.spa and an xpui/ folder", "the app's status/patcher treat it as stock (the .spa wins)");
    // keep Spotify as installed: to put back for a pretend update, and to compare with after Undo
    fs.rmSync(PRISTINE, { recursive: true, force: true });
    fs.cpSync(lay.appsDir, path.join(PRISTINE, "Apps"), { recursive: true });
    const tree = hashTree(lay.appsDir);
    const snapshots = snapshotHashes(lay);
    record(Object.keys(snapshots).length > 0, "Spotify's V8 snapshot (the code the patches go into)", Object.keys(snapshots).join(", ") || `none in ${lay.snapshotDir}`);
    let appVersion = null;
    try {
      appVersion = (await call("GET", "/api/health")).version;
    } catch { /* no app yet */ }
    saveState({ layout: lay, tree, snapshots, version: args["expect-version"] || null, appVersion, unpacked: dir && !spa });
    console.log(`kept ${Object.keys(tree).length} files of Spotify's Apps folder (${Object.keys(tree).join(", ").slice(0, 200)})`);
    // what the Spotify page shows before anything
    const s = await spotifyStatus();
    fs.writeFileSync(path.join(OUT, "spotify-status-before.json"), JSON.stringify(s, null, 2));
    record(s.spotifyInstalled === true && s.spotifyStore === false, "app finds Spotify", `${s.platform}, store ${s.spotifyStore}`);
    record(s.mode === "stock", "status: stock Spotify", `mode ${s.mode}`);
    record(!!s.spotifyVersion && (!args["expect-version"] || sameVersion(s.spotifyVersion, args["expect-version"])), "app detects Spotify's version",
      `${s.spotifyVersion}${args["expect-version"] ? ` (installer: ${args["expect-version"]})` : ""}; tested up to ${s.testedSpotifyVersion}`);
    record(s.writable === true, "Spotify's folder writable (as the app checks it)", String(s.writable));
    const broken = (s.patches || []).filter((p) => p.state === "broken" || p.state === "unknown");
    record(!broken.length, "lyrics patches fit this Spotify", broken.length ? `${broken.map((p) => `${p.id} ${p.state}`).join(", ")} (set ${s.updates?.activeSet?.version})` : `${patchSummary(s.patches)} (set ${s.updates?.activeSet?.version})`);
    record(s.setupDone === false && s.keepLyricsWorking === true, "not set up yet, Keep lyrics working on", `setupDone ${s.setupDone}, keepLyricsWorking ${s.keepLyricsWorking}`);
  },

  async "turn-on"() {
    if (skipIfBlocked()) return;
    fs.rmSync(BLOCKED, { force: true });
    const { blocked } = await pressTurnOn(args.label || "turn on");
    if (!blocked) await verifyPatched(args.label || "turned on");
  },

  async "verify-patched"() {
    if (skipIfBlocked()) return;
    await verifyPatched(args.label || "patched");
  },

  // what a Spotify update does to its files: its own Apps folder back as shipped, our folder gone
  async update() {
    if (skipIfBlocked()) return;
    const lay = layout();
    const as = args.as || "pristine";
    must(exists(path.join(PRISTINE, "Apps")), "Spotify's files as installed (kept by `pristine`)", PRISTINE);
    for (const n of fs.readdirSync(lay.appsDir)) fs.rmSync(path.join(lay.appsDir, n), { recursive: true, force: true });
    fs.cpSync(path.join(PRISTINE, "Apps"), lay.appsDir, { recursive: true });
    if (as === "unpacked" && exists(path.join(lay.appsDir, "xpui.spa"))) {
      unzipTo(path.join(lay.appsDir, "xpui.spa"), path.join(lay.appsDir, "xpui"));
      fs.rmSync(path.join(lay.appsDir, "xpui.spa"));
    }
    record(true, `pretend Spotify update (${as === "unpacked" ? "its files as an unpacked xpui/ folder" : "its own files back"})`, fs.readdirSync(lay.appsDir).join(", "));
    const s = await spotifyStatus();
    record(s.mode === "updated" && s.needsApply === true, `the Spotify page sees it ("Put lyrics back")`, `mode ${s.mode}`);
    const st = state();
    saveState({ ...st, updatedAt: Date.now() });
  },

  // the app puts lyrics back by itself: main.js looks every 60 s whether xpui.spa is back (spotifyFilesBack)
  async "wait-healed"() {
    if (skipIfBlocked()) return;
    const timeout = Number(args.timeout || 150);
    const expect = args.expect || "yes";
    if (expect === "plain") {
      record(null, "file watcher puts lyrics back", "the plain server has no watcher (it's in the desktop app's main.js)");
      return;
    }
    const t0 = state().updatedAt || Date.now();
    let s = null;
    while (Date.now() - t0 < timeout * 1000) {
      s = await spotifyStatus().catch(() => null);
      if (s?.mode === "patched") break;
      await sleep(3000);
    }
    const secs = Math.round((Date.now() - t0) / 1000);
    const healed = s?.mode === "patched";
    if (expect === "no" && !healed)
      finding("the 1-minute watcher doesn't notice an update that brings an unpacked xpui/ folder",
        `still "${s?.mode}" after ${secs} s: spotifyFilesBack() only looks for xpui.spa, so lyrics wait for the half-hourly check (or "Put lyrics back")`);
    else record(healed, "app put lyrics back by itself (file watcher)", healed ? `in ${secs} s${s.lastHeal ? `: ${s.lastHeal.message}` : ""}` : `still "${s?.mode}" after ${secs} s${s?.lastHeal ? ` (last heal: ${s.lastHeal.action} ${s.lastHeal.message})` : ""}`);
    if (healed) {
      record(s.lastHeal?.action === "repatched", "status tells the person (lastHeal)", s.lastHeal ? `${s.lastHeal.action}: ${s.lastHeal.message}` : "no lastHeal");
      await verifyPatched(args.label || "healed by the watcher");
    }
  },

  // the half-hourly check (and at start, and after sleep): S.heal()
  async heal() {
    if (skipIfBlocked()) return;
    const r = await call("POST", "/api/spotify/heal", undefined, { timeout: 300_000 });
    const s0 = await spotifyStatus();
    record(r.action === "repatched" || (r.action === "none" && s0.mode === "patched"), "half-hourly heal (POST /api/spotify/heal)",
      `${r.action}${r.message ? `: ${r.message}` : ""}${r.action === "none" ? " (the watcher had already done it)" : ""}`);
    await verifyPatched(args.label || "healed");
  },

  "put-back": async () => {
    if (skipIfBlocked()) return;
    const { blocked } = await pressTurnOn(args.label || "put back");
    if (!blocked) await verifyPatched(args.label || "put back");
  },

  // "Undo": everything of Spotify's exactly as installed
  async undo() {
    if (skipIfBlocked()) return;
    const st = state();
    const lay = layout();
    const r = await call("POST", "/api/spotify/uninstall", { restart: false }, { timeout: 300_000 });
    must(r?.ok === true, "Undo (POST /api/spotify/uninstall)", r?.log || JSON.stringify(r));
    const d = diffTrees(st.tree || {}, hashTree(lay.appsDir));
    record(d.same, "Spotify's files byte for byte as installed", d.same ? `${Object.keys(st.tree).length} files, same SHA-256` : listDiff(d));
    if (st.snapshots) {
      const sd = diffTrees(st.snapshots, snapshotHashes(lay));
      record(sd.same, "V8 snapshot untouched", sd.same ? "" : listDiff(sd));
    }
    const s = await spotifyStatus();
    record(s.mode === "stock" && s.setupDone === false, "status: stock again, not set up", `mode ${s.mode}, setupDone ${s.setupDone}`);
    // nothing left over in Spotify's folder from the app (the empty folders the tree check can't see)
    const left = ["xpui", "login"].filter((n) => !(st.tree && Object.keys(st.tree).some((k) => k.startsWith(n + "/"))) && exists(path.join(lay.appsDir, n)));
    record(!left.length, "no folders of the app's left in Spotify", left.join(", "));
  },

  // what Spotify's window loaded (Chromium's DevTools endpoint, when Spotify honours --remote-debugging-port)
  async cdp() {
    const port = Number(args.port || 9222);
    const until = Date.now() + Number(args.wait || 20) * 1000;
    const label = args.label || "Spotify";
    let targets = null;
    let seen = [];
    while (Date.now() < until) {
      try {
        targets = await (await fetch(`http://127.0.0.1:${port}/json/list`, { signal: AbortSignal.timeout(2000) })).json();
        seen = targets.filter((t) => t.type === "page").map((t) => t.url);
        if (targets.some((t) => t.type === "page" && /xpui|login/.test(t.url) && t.webSocketDebuggerUrl)) break;
      } catch { /* not up (yet) */ }
      await sleep(1000);
    }
    if (!targets) return record(null, `${label}: window inspected`, `no DevTools on port ${port} (Spotify ignores --remote-debugging-port): only "it starts and doesn't crash" is checked`);
    fs.writeFileSync(path.join(OUT, `spotify-cdp-${label.replace(/\W+/g, "-")}.json`), JSON.stringify(targets, null, 2));
    record(true, `${label}: window pages`, seen.join(", ") || "none");
    const page = targets.find((t) => t.type === "page" && /xpui/.test(t.url)) || targets.find((t) => t.type === "page" && t.webSocketDebuggerUrl);
    if (!page?.webSocketDebuggerUrl || typeof WebSocket === "undefined") return;
    const expr = `JSON.stringify({href: location.href, scripts: [...document.scripts].map((s) => s.getAttribute("src")).filter(Boolean),
      addOn: typeof window.__localLyrics, platform: typeof window.__localLyricsPlatform})`;
    try {
      const got = await new Promise((resolve, reject) => {
        const ws = new WebSocket(page.webSocketDebuggerUrl);
        const t = setTimeout(() => (ws.close(), reject(new Error("no answer"))), 8000);
        ws.onopen = () => ws.send(JSON.stringify({ id: 1, method: "Runtime.evaluate", params: { expression: expr, returnByValue: true } }));
        ws.onmessage = (m) => {
          const msg = JSON.parse(m.data);
          if (msg.id !== 1) return;
          clearTimeout(t);
          ws.close();
          resolve(msg.result?.result?.value ? JSON.parse(msg.result.result.value) : msg);
        };
        ws.onerror = () => reject(new Error("websocket error"));
      });
      fs.writeFileSync(path.join(OUT, `spotify-page-${label.replace(/\W+/g, "-")}.json`), JSON.stringify(got, null, 2));
      if (/xpui/.test(got.href || "")) {
        const want = args.patched === "true";
        record(!want || (got.scripts || []).includes(`/${EXT_FILE}`), `${label}: Spotify's window loads the add-on`, `${(got.scripts || []).join(", ")}; __localLyrics ${got.addOn}`);
      } else record(null, `${label}: Spotify's main window`, `only ${got.href} (not signed in: the main window with the add-on doesn't load)`);
    } catch (e) {
      record(null, `${label}: window inspected`, e.message);
    }
  },

  // Spotify's log/stderr: anything about our files is a failure; other errors are listed
  async "spotify-log"() {
    const label = args.label || "Spotify";
    const files = args._.filter(exists);
    if (!files.length) return record(null, `${label}: Spotify's log`, "no log written");
    const lines = files.flatMap((f) => fs.readFileSync(f, "latin1").split(/\r?\n/));
    const ours = lines.filter((l) => /local-lyrics-studio|xpui-modules\.js|__localLyrics|Local Lyrics|dwp-now-playing-bar/i.test(l) && /error|uncaught|fail|refused|violat/i.test(l));
    const errs = lines.filter((l) => /Uncaught|SyntaxError|TypeError|ReferenceError|:ERROR:|FATAL/i.test(l));
    record(ours.length === 0, `${label}: no errors about the patch or add-on in Spotify's log`, ours.length ? ours.slice(0, 3).map((l) => l.slice(0, 160)).join(" | ") : `${lines.length} lines in ${files.map((f) => path.basename(f)).join(", ")}`);
    if (errs.length) record(null, `${label}: other errors in Spotify's log`, `${errs.length}: ${errs.slice(0, 2).map((l) => l.slice(0, 140)).join(" | ")}`);
  },

  // a pretend Spotify for a local run: from a dump of the real one (xpui.spa + v8_context_snapshot.bin[.gz]), or made up
  async fake() {
    const dir = path.resolve(args.dir || "spotify-fake");
    const version = args.version || "1.3.6.1921";
    fs.rmSync(dir, { recursive: true, force: true });
    for (const d of ["Apps", "snap", "support/Users/me-user"]) fs.mkdirSync(path.join(dir, d), { recursive: true });
    fs.writeFileSync(path.join(dir, "support/prefs"), `app.last-launched-version="${version}"\n`);
    const from = args.from && path.resolve(args.from);
    if (from) {
      fs.copyFileSync(path.join(from, "xpui.spa"), path.join(dir, "Apps/xpui.spa"));
      const snap = ["v8_context_snapshot.bin", "v8_context_snapshot.bin.gz"].map((f) => path.join(from, f)).find(exists);
      if (!snap) throw new Error(`no v8_context_snapshot.bin(.gz) in ${from}`);
      const bytes = fs.readFileSync(snap);
      fs.writeFileSync(path.join(dir, "snap/v8_context_snapshot.bin"), snap.endsWith(".gz") ? zlib.gunzipSync(bytes) : bytes);
    } else {
      // the same made-up Spotify as the app's own api.test.mjs
      const modules = "var __webpack_modules__={1:function(){let t=!!e&&(0,o.U_m)(e);queryFn:async()=>!!e&&await (0,l.z)(i,e);" +
        "queryFn:async()=>e&&i?await f(u,e,i,d,h):S;let a=async(e,t,i,a,o)=>{let s=(0,r.o_h)(t).id;}" +
        ";async function yC(){let e=(0,nv.My)();{let{createPlatformDesktop:t}=await Promise.resolve().then(i.bind(i,50454));return t(e)}}};\n//# sourceMappingURL=xpui-modules.js.map";
      fs.writeFileSync(path.join(dir, "snap/v8_context_snapshot.bin"), Buffer.concat([Buffer.from("garbage\0\0"), Buffer.from(modules, "utf16le"), Buffer.from("\0\0more")]));
      fs.writeFileSync(path.join(dir, "Apps/xpui.spa"), zip({
        "index.html": '<!doctype html><html><head></head><body><script defer="defer" src="/xpui-snapshot.js"></script></body></html>',
        "xpui-snapshot.js": "/*snapshot*/",
        [BAR]: "e?.item?.uri&&(0,tP.U_m)(e?.item?.uri)?{entityTypeSupportLyrics:1};d=(0,c.NC)(eN.L$q)===eN.vkU.CONTROL,{toggleLyrics:u};e.state.cinemaState;sV=e=>{let t=(0,sd.Ui)();return(0,s.jsx)(sU,{...e,podcastControls:t})}",
      }));
    }
    fs.writeFileSync(path.join(dir, "Apps/login.spa"), zip({ "index.html": "<!doctype html><html><body>login</body></html>" }));
    const lay = { platform: process.platform === "win32" ? "win32" : process.platform, app: dir, appsDir: path.join(dir, "Apps"), snapshotDir: path.join(dir, "snap"),
      prefsPath: path.join(dir, "support/prefs"), usersDir: path.join(dir, "support/Users") };
    fs.writeFileSync(path.join(dir, "layout.json"), JSON.stringify(lay));
    console.log(JSON.stringify(lay));
  },
};

function skipIfBlocked() {
  if (!exists(BLOCKED)) return false;
  record(null, `${cmd} ${args.label || args.as || ""}`.trim(), "not run: macOS App Management blocked the app from changing Spotify (see the FINDING above)");
  return true;
}

if (!commands[cmd]) {
  console.error(`Unknown command "${cmd}". One of: ${Object.keys(commands).join(", ")}`);
  process.exit(2);
}
try {
  await commands[cmd]();
} catch (e) {
  if (!(e instanceof Stop)) record(false, `spotify ${cmd} stopped`, e.message);
}
if (failed) process.exitCode = 1;
