#!/usr/bin/env node
// The platform-neutral half of the installed-app smoke test (.github/workflows/installed-smoke.yml): everything that
// talks to the running app's local server and looks at the files it wrote. Installing, starting and quitting the app
// are done by mac.sh / windows.ps1; this script only needs the app (or the plain server) to be running.
//
// No dependencies: Node 18+ (fetch, FormData, Blob).
//
//   node smoke.mjs fresh-home                         the app's data folder isn't there yet (a first start)
//   node smoke.mjs health  --version 2.10.37 [--desktop true] [--ffmpeg auto|true|false|any] [--timeout 180]
//   node smoke.mjs api     [--mp3 file]               import, lyrics + timings, rename, delete + undo (disk each time)
//   node smoke.mjs seed    [--mp3 file]               import + lyrics + rename + settings, for an update test
//   node smoke.mjs verify  [--label after-restart]    what api/seed left is still there, word for word
//   node smoke.mjs log     [--label X] [--allow re] [--from-version V] [--expect-quit true]
//                                                     the app's log has no errors / crashes
//   node smoke.mjs summary                            the results as a table (and in the job summary); exit 1 on FAIL
//
// Results go to $SMOKE_OUT (default ./smoke-out): results.jsonl, state.json, port. The app's data folder is
// $LLS_HOME when set, else ~/.local-lyrics-studio (what the app itself uses).
import fs from "node:fs";
import path from "node:path";
import os from "node:os";

const OUT = path.resolve(process.env.SMOKE_OUT || "smoke-out");
fs.mkdirSync(OUT, { recursive: true });
const HOME = process.env.LLS_HOME || path.join(os.homedir(), ".local-lyrics-studio");
const PORTS = Array.from({ length: 10 }, (_, i) => 8765 + i); // 8765, then the first free of 8766-8774
const RESULTS = path.join(OUT, "results.jsonl");
const STATE = path.join(OUT, "state.json");

const [cmd, ...rest] = process.argv.slice(2);
const args = {};
for (let i = 0; i < rest.length; i++) {
  if (!rest[i].startsWith("--")) continue;
  const k = rest[i].slice(2);
  args[k] = rest[i + 1] !== undefined && !rest[i + 1].startsWith("--") ? rest[++i] : "true";
}
const PHASE = args.phase || process.env.SMOKE_PHASE || cmd;

// ---------------------------------------------------------------- results
let failed = 0;
function record(ok, check, detail = "") {
  const row = { phase: PHASE, check, ok: ok === null ? "skip" : ok ? "ok" : "FAIL", detail: String(detail).replace(/\s+/g, " ").slice(0, 300), at: new Date().toISOString() };
  fs.appendFileSync(RESULTS, JSON.stringify(row) + "\n");
  console.log(`${row.ok.padEnd(4)}  [${PHASE}] ${check}${row.detail ? "  — " + row.detail : ""}`);
  if (ok === false) failed++;
  return ok;
}
// a check that has to pass for the rest to mean anything
function must(ok, check, detail) {
  if (!record(ok, check, detail)) throw new Stop(check);
}
class Stop extends Error {}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const readState = () => (fs.existsSync(STATE) ? JSON.parse(fs.readFileSync(STATE, "utf8")) : {});
const writeState = (s) => fs.writeFileSync(STATE, JSON.stringify(s, null, 2));

// ---------------------------------------------------------------- the app's server
let BASE = null;
function base() {
  if (BASE) return BASE;
  const p = args.port || process.env.SMOKE_PORT || (fs.existsSync(path.join(OUT, "port")) ? fs.readFileSync(path.join(OUT, "port"), "utf8").trim() : "");
  if (!p) throw new Error("No port: run `health` first (or pass --port)");
  return (BASE = `http://127.0.0.1:${p}`);
}
// like the app's own window: same-origin requests, JSON said as JSON
async function call(method, route, body, { timeout = 60_000, raw = false } = {}) {
  const headers = {};
  let data;
  if (body instanceof FormData) data = body;
  else if (body !== undefined) {
    headers["content-type"] = "application/json";
    data = JSON.stringify(body);
  }
  const ctl = AbortSignal.timeout(timeout);
  const res = await fetch(base() + route, { method, headers, body: data, signal: ctl });
  if (raw) return res;
  const text = await res.text();
  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch { /* not JSON */ }
  if (!res.ok) throw Object.assign(new Error(`${method} ${route} → ${res.status}: ${(json?.detail || text).slice(0, 200)}`), { status: res.status, json });
  return json;
}
const idPath = (id) => Buffer.from(String(id), "base64url").toString("utf8"); // the app's song ids are their paths
const exists = (p) => {
  try {
    fs.statSync(p);
    return true;
  } catch {
    return false;
  }
};

// ---------------------------------------------------------------- ID3 (read straight from the file on disk)
// Just enough of ID3v2.3 / 2.4 to read back what the app says it wrote: TIT2, TPE1, USLT, SYLT.
function decodeText(buf, enc) {
  if (enc === 0) return buf.toString("latin1");
  if (enc === 3) return buf.toString("utf8");
  if (enc === 2) return Buffer.from(buf).swap16().toString("utf16le");
  // 1: UTF-16 with a BOM (each string may have its own)
  if (buf[0] === 0xfe && buf[1] === 0xff) return Buffer.from(buf.subarray(2, 2 + ((buf.length - 2) & ~1))).swap16().toString("utf16le");
  if (buf[0] === 0xff && buf[1] === 0xfe) return buf.subarray(2).toString("utf16le");
  return buf.toString("utf16le");
}
// split at the encoding's terminator: [text bytes, rest]
function cut(buf, enc) {
  if (enc === 1 || enc === 2) {
    for (let i = 0; i + 1 < buf.length; i += 2) if (buf[i] === 0 && buf[i + 1] === 0) return [buf.subarray(0, i), buf.subarray(i + 2)];
    return [buf, Buffer.alloc(0)];
  }
  const i = buf.indexOf(0);
  return i < 0 ? [buf, Buffer.alloc(0)] : [buf.subarray(0, i), buf.subarray(i + 1)];
}
const unsync = (b) => {
  const out = [];
  for (let i = 0; i < b.length; i++) {
    out.push(b[i]);
    if (b[i] === 0xff && b[i + 1] === 0x00) i++;
  }
  return Buffer.from(out);
};
const synchsafe = (b, at) => (b[at] << 21) | (b[at + 1] << 14) | (b[at + 2] << 7) | b[at + 3];
export function readId3(file) {
  const fd = fs.openSync(file, "r");
  try {
    const head = Buffer.alloc(10);
    fs.readSync(fd, head, 0, 10, 0);
    if (head.toString("latin1", 0, 3) !== "ID3") return { version: null, frames: {} };
    const ver = head[3];
    const flags = head[5];
    const size = synchsafe(head, 6);
    let tag = Buffer.alloc(size);
    fs.readSync(fd, tag, 0, size, 10);
    if (ver < 4 && flags & 0x80) tag = unsync(tag);
    let at = 0;
    if (flags & 0x40) at = ver === 4 ? synchsafe(tag, 0) : tag.readUInt32BE(0) + 4; // extended header
    const frames = {};
    while (at + 10 <= tag.length) {
      const id = tag.toString("latin1", at, at + 4);
      if (!/^[A-Z0-9]{4}$/.test(id)) break; // padding
      const len = ver === 4 ? synchsafe(tag, at + 4) : tag.readUInt32BE(at + 4);
      const fflags = tag.readUInt16BE(at + 8);
      let data = tag.subarray(at + 10, at + 10 + len);
      at += 10 + len;
      if (ver === 4 && fflags & 0x0002) data = unsync(data);
      if (ver === 4 && fflags & 0x0001) data = data.subarray(4); // data length indicator
      if (fflags & (ver === 4 ? 0x000c : 0x00c0)) continue; // compressed / encrypted: not ours to read
      (frames[id] ||= []).push(data);
    }
    const text = (id) => {
      const f = frames[id]?.[0];
      return f ? decodeText(f.subarray(1), f[0]).replace(/\0+$/, "") : null;
    };
    const uslt = (frames.USLT || []).map((f) => {
      const enc = f[0];
      const [, after] = cut(f.subarray(4), enc);
      return decodeText(after, enc).replace(/\0+$/, "");
    });
    const sylt = (frames.SYLT || []).map((f) => {
      const enc = f[0];
      const format = f[4];
      let [, b] = cut(f.subarray(6), enc);
      const rows = [];
      while (b.length > 4) {
        const [t, after] = cut(b, enc);
        if (after.length < 4) break;
        rows.push({ text: decodeText(t, enc), time: after.readUInt32BE(0) });
        b = after.subarray(4);
      }
      return { format, rows };
    });
    return { version: `2.${ver}`, title: text("TIT2"), artist: text("TPE1"), uslt, sylt, frameIds: Object.keys(frames) };
  } finally {
    fs.closeSync(fd);
  }
}

// ---------------------------------------------------------------- an MP3 to import
// The real one when given (the app's test fixture, a few seconds of speech); otherwise 5 s of silent MPEG-1 Layer III
// frames (128 kbit/s, 44.1 kHz, a frame of zeros decodes to silence). No ffmpeg needed.
function mp3Bytes() {
  if (args.mp3 && exists(args.mp3)) return { bytes: fs.readFileSync(args.mp3), from: path.basename(args.mp3) };
  const frame = Buffer.alloc(417);
  frame.writeUInt32BE(0xfffb9004, 0); // sync, MPEG-1, Layer III, no CRC, 128k, 44.1k, no padding, stereo
  return { bytes: Buffer.concat(Array.from({ length: 192 }, () => frame)), from: "made-up silence" };
}

// ---------------------------------------------------------------- what's saved, and checking it
const RUN = Date.now().toString(36).slice(-5);
const LYRICS = [`smoke line one ${RUN}`, "二行目のテスト", `smoke line three ${RUN}`];
const SYNCED = LYRICS.map((text, i) => ({ ms: 1000 + i * 1500, text }));
const NAME = { artist: "Smoke Artist", title: `Smoke Song ${RUN}` };
const RENAMED = { artist: "Smoke Artist", title: `Smoke Renamed ${RUN}` };
const SETTINGS = { translateTo: "ja", volumeLevel: "loud", openAtLogin: false };

/** what the app says about a song, and what's in its file, matches what was saved */
async function checkSong(id, want, label) {
  const s = await call("GET", `/api/songs/${id}`);
  const p = idPath(s.id || id);
  must(exists(p), `${label}: song file on disk`, p);
  const lyricsOk = String(s.lyrics || "").trim() === want.lyrics.join("\n");
  record(lyricsOk, `${label}: app reads the lyrics back`, lyricsOk ? `${want.lyrics.length} lines` : JSON.stringify(s.lyrics).slice(0, 120));
  const rows = s.synced || s.syncedLines || [];
  const syncOk = rows.length === want.synced.length && want.synced.every((r, i) => Math.abs((rows[i]?.ms ?? -1e9) - r.ms) <= 10 && rows[i]?.text === r.text);
  record(syncOk, `${label}: app reads the timings back`, syncOk ? want.synced.map((r) => r.ms).join("/") + " ms" : JSON.stringify(rows).slice(0, 160));
  if (want.title) record(s.title === want.title && (s.artist || "") === want.artist, `${label}: app shows the name`, `${s.artist} – ${s.title}`);
  // the file itself
  let tag;
  try {
    tag = readId3(p);
  } catch (e) {
    return record(false, `${label}: tags in the file`, e.message);
  }
  const fileLyrics = (tag.uslt || []).map((t) => t.trim());
  record(fileLyrics.includes(want.lyrics.join("\n")) || fileLyrics.some((t) => want.lyrics.every((l) => t.includes(l))),
    `${label}: lyrics in the file (USLT)`, `ID3v${tag.version}, ${fileLyrics.length} USLT`);
  const sy = (tag.sylt || []).find((x) => x.rows.length);
  const rowsOk = sy && want.synced.every((r) => sy.rows.some((x) => x.text.replace(/^\n/, "") === r.text && Math.abs(x.time - r.ms) <= 10));
  record(!!rowsOk, `${label}: timings in the file (SYLT)`, sy ? `${sy.rows.length} rows, format ${sy.format}` : `no SYLT (frames: ${(tag.frameIds || []).join(",")})`);
  if (want.title) record(tag.title === want.title && (tag.artist || "") === want.artist, `${label}: name in the file (TIT2/TPE1)`, `${tag.artist} – ${tag.title}`);
  return s;
}

async function importSong() {
  const { bytes, from } = mp3Bytes();
  const before = await call("GET", "/api/songs");
  record(Array.isArray(before), "library lists", `${before?.length} songs before`);
  const fd = new FormData();
  fd.append("file", new Blob([bytes], { type: "audio/mpeg" }), `${NAME.artist} - ${NAME.title}.mp3`);
  const s = await call("POST", "/api/import/file", fd, { timeout: 180_000 });
  must(!!s?.id, "import an MP3", `${from}, ${bytes.length} bytes → ${s?.artist} – ${s?.title}`);
  const p = idPath(s.id);
  const settings = await call("GET", "/api/settings");
  must(exists(p) && fs.statSync(p).size > 1000, "imported file on disk", p);
  record(path.relative(fs.realpathSync(settings.libraryDir), fs.realpathSync(p)).split(/[\\/]/).length === 1, "it's in the library folder", settings.libraryDir);
  const after = await call("GET", "/api/songs");
  record(after.some((x) => x.id === s.id), "library lists the new song", `${after.length} songs now`);
  return { song: s, settings };
}

async function saveLyrics(id) {
  const s = await call("PUT", `/api/songs/${id}`, { lyrics: LYRICS.join("\n"), synced: SYNCED });
  must(!!s?.id, "save lyrics + timings", `${SYNCED.length} lines`);
  return checkSong(s.id, { lyrics: LYRICS, synced: SYNCED }, "after saving lyrics");
}

async function rename(id, to) {
  const oldPath = idPath(id);
  const s = await call("PUT", `/api/songs/${id}`, to);
  must(!!s?.id, "rename in details", `${to.artist} – ${to.title}`);
  const p = idPath(s.id);
  record(path.basename(p, path.extname(p)) === `${to.artist} - ${to.title}`, "file renamed to match", path.basename(p));
  record(!exists(oldPath) || path.resolve(oldPath).toLowerCase() === path.resolve(p).toLowerCase(), "old file name gone", path.basename(oldPath));
  await checkSong(s.id, { lyrics: LYRICS, synced: SYNCED, ...to }, "after rename");
  return s;
}

// ---------------------------------------------------------------- commands
const commands = {
  // a first start: nothing of the app's yet
  async "fresh-home"() {
    record(!exists(HOME), "no app data before the first start", HOME);
    const lib = path.join(os.homedir(), "Music", "Local Lyrics");
    record(!exists(lib) || fs.readdirSync(lib).length === 0, "no library folder yet", lib);
  },

  async health() {
    const want = args.version;
    const until = Date.now() + Number(args.timeout || 180) * 1000;
    let h = null;
    let port = null;
    let last = "";
    while (Date.now() < until && !h) {
      for (const p of PORTS) {
        try {
          const r = await fetch(`http://127.0.0.1:${p}/api/health`, { signal: AbortSignal.timeout(2000) });
          const j = await r.json();
          if (j && typeof j.version === "string") {
            h = j;
            port = p;
            break;
          }
        } catch (e) {
          last = e.cause?.code || e.message;
        }
      }
      if (!h) await sleep(1000);
    }
    must(!!h, "app answers /api/health", h ? `port ${port}` : `nothing on ${PORTS[0]}–${PORTS.at(-1)} after ${args.timeout || 180} s (${last})`);
    fs.writeFileSync(path.join(OUT, "port"), String(port));
    fs.writeFileSync(path.join(OUT, `health-${PHASE}.json`), JSON.stringify(h, null, 2));
    BASE = `http://127.0.0.1:${port}`;
    record(port === 8765 ? true : null, "on the usual port 8765", port === 8765 ? "" : `on ${port} (8765 was busy or not tried first)`);
    if (want) must(h.version === want, "version", `${h.version}${h.version === want ? "" : ` (expected ${want})`}`);
    const desktop = (args.desktop ?? "true") === "true";
    record(h.desktop === desktop, "desktop", String(h.desktop));
    record(h.platform === process.platform, "platform", h.platform);
    // ffmpeg: what this computer has (the app doesn't bring its own). auto = on the PATH here.
    const ff = args.ffmpeg || "auto";
    if (ff !== "any") {
      const expect = ff === "auto" ? onPath("ffmpeg") : ff === "true";
      record(h.ffmpeg === expect, "ffmpeg as expected", `app says ${h.ffmpeg}, expected ${expect}`);
    } else record(null, "ffmpeg", String(h.ffmpeg));
    record(h.ytdlp === true, "yt-dlp", String(h.ytdlp));
    if ("libraryMissing" in h) record(h.libraryMissing == null, "library folder there", String(h.libraryMissing));
    // the window's page is served (the installed app's own files are complete)
    try {
      const r = await fetch(BASE + "/", { signal: AbortSignal.timeout(10_000) });
      const t = await r.text();
      record(r.ok && /<html/i.test(t) && !/interface files are missing/.test(t), "window page served", `${r.status}, ${t.length} bytes`);
    } catch (e) {
      record(false, "window page served", e.message);
    }
  },

  // the whole API round: import, lyrics, rename, delete + undo
  async api() {
    const { song } = await importSong();
    let s = await saveLyrics(song.id);
    if (s.title !== NAME.title || (s.artist || "") !== NAME.artist) s = await rename(s.id, NAME); // a known name first
    s = await rename(s.id, RENAMED);
    const p = idPath(s.id);
    // delete, then undo
    const del = await call("DELETE", `/api/songs/${s.id}`);
    must(del?.ok && del.undo, "delete", `mode ${del?.mode}`);
    record(del.mode === "trash", "deleted into the app's trash", del.mode);
    record(!exists(p), "file gone from the library", path.basename(p));
    const trash = path.join(HOME, "trash");
    const inTrash = exists(trash) ? fs.readdirSync(trash).filter((n) => n.endsWith(path.basename(p))) : [];
    record(inTrash.length === 1, "file in the app's trash", inTrash.join(", ") || `nothing in ${trash}`);
    const list = await call("GET", "/api/songs");
    record(!list.some((x) => x.id === s.id), "library doesn't list it");
    const back = await call("POST", "/api/songs/restore", { undo: del.undo });
    must(back?.ok && back.id, "undo the delete");
    record(back.id === s.id && exists(p), "file back where it was", path.basename(p));
    const list2 = await call("GET", "/api/songs");
    record(list2.some((x) => x.id === back.id), "library lists it again");
    await checkSong(back.id, { lyrics: LYRICS, synced: SYNCED, ...RENAMED }, "after undo");
    writeState({ id: back.id, path: p, lyrics: LYRICS, synced: SYNCED, ...RENAMED, songs: list2.length });
  },

  // for the update test: a song and settings made by the older version
  async seed() {
    const { song } = await importSong();
    let s = await saveLyrics(song.id);
    s = await rename(s.id, RENAMED);
    const out = await call("PUT", "/api/settings", { ...(await call("GET", "/api/settings")), ...SETTINGS });
    const set = Object.entries(SETTINGS).every(([k, v]) => out[k] === v);
    record(set, "settings changed", JSON.stringify(Object.fromEntries(Object.keys(SETTINGS).map((k) => [k, out[k]]))));
    const list = await call("GET", "/api/songs");
    writeState({ id: s.id, path: idPath(s.id), lyrics: LYRICS, synced: SYNCED, ...RENAMED, settings: SETTINGS, songs: list.length });
  },

  // after a restart or an update: everything is still as it was left
  async verify() {
    const st = readState();
    must(!!st.id, "state from before", STATE);
    must(exists(st.path), "song file still on disk", st.path);
    const list = await call("GET", "/api/songs");
    record(list.length === st.songs, "same number of songs", `${list.length} (was ${st.songs})`);
    const hit = list.find((x) => x.id === st.id) || list.find((x) => x.title === st.title && x.artist === st.artist);
    must(!!hit, "library still lists the song", `${st.artist} – ${st.title}`);
    record(hit.lyricsState === "synced", "still synced", hit.lyricsState);
    await checkSong(hit.id, st, args.label || "after restart");
    if (st.settings) {
      const now = await call("GET", "/api/settings");
      for (const [k, v] of Object.entries(st.settings)) record(now[k] === v, `setting ${k} kept`, `${JSON.stringify(now[k])} (was set to ${JSON.stringify(v)})`);
    }
    // an older version's song is shown with the same id (its path) by the new one
    record(hit.id === st.id, "same song id", hit.id === st.id ? "" : `${hit.id} ≠ ${st.id}`);
  },

  // the app's log (~/.local-lyrics-studio/logs/app.log): no errors, no crashes
  async log() {
    const file = args.file || path.join(HOME, "logs", "app.log");
    if (!exists(file)) {
      if (args.optional === "true") return record(null, `app.log (${args.label || "log"})`, "no log file (plain server)");
      must(false, "app.log written", file);
    }
    const text = fs.readFileSync(file, "utf8");
    fs.copyFileSync(file, path.join(OUT, `app-${args.label || PHASE}.log`));
    let lines = text.split(/\r?\n/).filter(Boolean);
    // only what this version wrote (after an update the log goes on from the older version's lines)
    if (args["from-version"]) {
      const first = lines.findIndex((l) => l.includes(`Local Lyrics ${args["from-version"]} starting`));
      lines = first < 0 ? [] : lines.slice(first);
      if (first < 0) record(false, `log: ${args["from-version"]} started`, "no start line for it");
    }
    const allow = args.allow || process.env.SMOKE_LOG_ALLOW ? new RegExp(args.allow || process.env.SMOKE_LOG_ALLOW, "i") : null;
    const bad = lines.filter((l) => /^\S+Z (error|crash) /.test(l) && !(allow && allow.test(l)));
    const warns = lines.filter((l) => /^\S+Z warn /.test(l));
    const starts = lines.filter((l) => / starting \(/.test(l));
    const quits = lines.filter((l) => /quitting:/.test(l));
    if (args.version) record(starts.some((l) => l.includes(`Local Lyrics ${args.version} starting`)), `log: ${args.version} started`, starts.at(-1)?.slice(25) || "no start line");
    record(bad.length === 0, `log: no errors (${args.label || PHASE})`, bad.length ? bad.slice(0, 3).map((l) => l.slice(25, 160)).join(" | ") : `${lines.length} lines, ${warns.length} warnings, ${starts.length} starts, ${quits.length} quits`);
    for (const w of warns.slice(0, 5)) console.log("      warn:", w.slice(25, 200));
    if (args["expect-quit"] === "true") record(quits.length > 0, "log: the quit was noted", quits.at(-1)?.slice(25) || "no 'quitting:' line (closed without quitting)");
  },

  // anything a platform script wants in the table
  async note() {
    const ok = args.ok === "true" ? true : args.ok === "false" ? false : null;
    record(ok, args.check || "note", args.detail || "");
  },

  async summary() {
    const rows = exists(RESULTS) ? fs.readFileSync(RESULTS, "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l)) : [];
    const fails = rows.filter((r) => r.ok === "FAIL");
    const title = args.title || "Installed app smoke test";
    const w = (s, n) => String(s).padEnd(n).slice(0, n);
    console.log(`\n${title}: ${rows.length - fails.length}/${rows.length} ok${fails.length ? `, ${fails.length} FAILED` : ""}`);
    console.log(`${w("result", 6)} ${w("phase", 14)} ${w("check", 46)} detail`);
    console.log("-".repeat(110));
    for (const r of rows) console.log(`${w(r.ok, 6)} ${w(r.phase, 14)} ${w(r.check, 46)} ${r.detail}`);
    if (process.env.GITHUB_STEP_SUMMARY) {
      const esc = (s) => String(s).replace(/\|/g, "\\|");
      const md = [`### ${title}: ${fails.length ? `❌ ${fails.length} failed` : "✅ all passed"} (${rows.length} checks)`, "",
        "| | phase | check | detail |", "|---|---|---|---|",
        ...rows.map((r) => `| ${r.ok === "ok" ? "✅" : r.ok === "skip" ? "➖" : "❌"} | ${esc(r.phase)} | ${esc(r.check)} | ${esc(r.detail)} |`), ""];
      fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, md.join("\n") + "\n");
    }
    if (!rows.length) {
      console.log("No results at all: the test stopped before its first check.");
      process.exitCode = 1;
    }
    if (fails.length) process.exitCode = 1;
  },
};

// where the app itself looks for a program (findTool in the app's server/library.js): PATH, then the usual installers'
// folders, so "auto" expects what the app will find
function onPath(name) {
  const win = process.platform === "win32";
  const home = os.homedir();
  const dirs = [path.join(HOME, "tools"), ...(process.env.PATH || process.env.Path || "").split(path.delimiter).map((d) => d.trim().replace(/^"(.*)"$/, "$1")).filter(Boolean)];
  if (win) {
    const local = process.env.LOCALAPPDATA || path.join(home, "AppData", "Local");
    dirs.push(path.join(local, "Microsoft", "WinGet", "Links"), path.join(home, "scoop", "shims"),
      path.join(process.env.ProgramData || "C:\\ProgramData", "chocolatey", "bin"), path.join(process.env.ProgramFiles || "C:\\Program Files", "ffmpeg", "bin"));
  } else dirs.push("/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/usr/bin");
  return dirs.some((d) => (win ? [".exe", ""] : [""]).some((e) => {
    try {
      fs.accessSync(path.join(d, name + e), fs.constants.X_OK);
      return fs.statSync(path.join(d, name + e)).isFile();
    } catch {
      return false;
    }
  }));
}

if (!commands[cmd]) {
  console.error(`Unknown command "${cmd}". One of: ${Object.keys(commands).join(", ")}`);
  process.exit(2);
}
try {
  await commands[cmd]();
} catch (e) {
  if (!(e instanceof Stop)) record(false, `${cmd} stopped`, e.message);
}
if (failed && cmd !== "summary") process.exitCode = 1;
