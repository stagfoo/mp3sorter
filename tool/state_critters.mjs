#!/usr/bin/env node
// Renders MP3 Sorter's state critters as transparent animated WebPs, from the web canvas (ported from Filefoto tk-44bb for tk-ab66).
//
// The critter in the app is the 3D one the design page draws: stagfoo-design web/critter3d.js,
// <sf-critter3d name="mp3sorter" mood="...">, the pinned mascot (seed 981744, face ^ ᴗ ^, flat fills),
// each state playing its tokens.json "stateMoves" clip (vinish.dev mocap, CC BY 4.0):
//   idle Idle, happy Dance, success Clapping, error Death, empty Sitting On Ground,
//   loading Jumping Jacks, offline Look Around.
// Nothing is redrawn in Flutter: every frame here is the web canvas's own pixels.
//
// How: the stagfoo-design commit this app pins in pubspec.yaml is exported (git archive) from the local
// clone, a capture page is served next to its web/ files, and headless Chrome steps each state's clip
// one frame at a time (LiveCritter.draw(0, t), the same call the live ticker makes), cropped to the area
// every frame of that state covers. Then img2webp packs each state into one looping WebP with alpha,
// which Flutter's Image plays as is (no video plugin, and video decoders on Android drop alpha).
//
// Writes:
//   assets/critter/<state>.webp     the looping animation, transparent
//   assets/critter/<state>.png      its first frame, for reduced motion
//   lib/ui/critter_clips.dart       per state: the asset, its pixel size, and where the critter's
//                                   standing box sits in it, so every state shows at the same scale
//
// Needs: google-chrome, img2webp (libwebp), git, network for three.js (jsdelivr) on first load.
// Usage:  node tool/state_critters.mjs [path/to/stagfoo-design]   (default ../stagfoo-design)
import { execFileSync, spawn } from "node:child_process";
import { createServer } from "node:http";
import { mkdtempSync, mkdirSync, readFileSync, writeFileSync, rmSync, readdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname, extname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const DESIGN = resolve(process.argv[2] || join(ROOT, "..", "stagfoo-design"));
const NAME = "mp3sorter";
const STATES = ["idle", "happy", "success", "error", "empty", "loading", "offline"];
const FPS = 30; // the clips' own rate
const SIZE = 160; // css px of the standing critter on the capture page
const DPR = 2; // so the standing critter is ~320 px tall: sharp at 110 dp on a 3x phone

const pub = readFileSync(join(ROOT, "pubspec.yaml"), "utf8");
const ref = pub.match(/stagfoo_design:[\s\S]*?ref:\s*(\S+)/)?.[1];
if (!ref) throw new Error("no stagfoo_design ref in pubspec.yaml");

const work = mkdtempSync(join(tmpdir(), "state-critters-"));
try {
  try { execFileSync("git", ["-C", DESIGN, "cat-file", "-e", ref + "^{commit}"]); }
  catch { execFileSync("git", ["-C", DESIGN, "fetch", "-q", "origin"]); }
  execFileSync("sh", ["-c", `git -C "${DESIGN}" archive ${ref} web | tar -x -C "${work}"`]);
  const web = join(work, "web"), frames = join(work, "frames");
  mkdirSync(frames);
  writeFileSync(join(web, "capture.html"), capturePage());

  const meta = {};
  let finish;
  const done = new Promise((r) => (finish = r));
  const types = { ".html": "text/html", ".js": "text/javascript", ".json": "application/json" };
  const server = createServer((req, res) => {
    const u = new URL(req.url, "http://x");
    if (req.method === "POST") {
      const chunks = [];
      req.on("data", (c) => chunks.push(c));
      req.on("end", () => {
        const body = Buffer.concat(chunks);
        if (u.pathname === "/frame") {
          const st = u.searchParams.get("state"), i = +u.searchParams.get("i");
          mkdirSync(join(frames, st), { recursive: true });
          writeFileSync(join(frames, st, String(i).padStart(4, "0") + ".png"), Buffer.from(body.toString(), "base64"));
        } else if (u.pathname === "/meta") Object.assign(meta, JSON.parse(body));
        else if (u.pathname === "/log") console.log("  page:", body.toString());
        else if (u.pathname === "/done") finish(body.toString());
        res.end("ok");
      });
      return;
    }
    try {
      const f = join(web, decodeURIComponent(u.pathname)), body = readFileSync(f);
      res.writeHead(200, { "content-type": types[extname(f)] || "application/octet-stream" });
      res.end(body);
    } catch { res.writeHead(404); res.end(); }
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const url = `http://127.0.0.1:${server.address().port}/capture.html`;
  console.log(`==> stagfoo-design ${ref}, capturing ${STATES.length} states`);
  const chrome = spawn("google-chrome", ["--headless=new", "--no-first-run", "--no-default-browser-check",
    `--user-data-dir=${join(work, "profile")}`, "--use-angle=swiftshader", "--enable-unsafe-swiftshader",
    "--force-prefers-reduced-motion", `--force-device-scale-factor=${DPR}`, "--window-size=900,900", url], { stdio: "ignore" });
  const timer = setTimeout(() => finish("timeout"), 10 * 60 * 1000);
  const result = await done;
  clearTimeout(timer); chrome.kill(); server.close();
  if (result !== "ok") throw new Error("capture failed: " + result);

  const out = join(ROOT, "assets", "critter");
  mkdirSync(out, { recursive: true });
  for (const st of STATES) {
    const dir = join(frames, st), files = readdirSync(dir).sort().map((f) => join(dir, f));
    const ms = Math.round(1000 / FPS);
    execFileSync("img2webp", ["-loop", "0", "-min_size", "-lossy", "-q", "82", "-m", "6", "-d", String(ms), ...files, "-o", join(out, st + ".webp")]);
    writeFileSync(join(out, st + ".png"), readFileSync(files[0]));
    console.log(`  ${st}: ${files.length} frames, ${meta[st].w}x${meta[st].h}, clip ${meta[st].clip}`);
  }
  writeFileSync(join(ROOT, "lib", "ui", "critter_clips.dart"), dartManifest(meta, ref));
  console.log("==> assets/critter/*.webp, lib/ui/critter_clips.dart");
} finally {
  rmSync(work, { recursive: true, force: true });
}

function capturePage() {
  return `<!doctype html><meta charset="utf-8"><body style="margin:0;background:transparent">
<div id="host"></div>
<script type="module">
import { loadMoves } from "./critter3d.js";
const post = (p, b) => fetch(p, { method: "POST", body: b });
const STATES = ${JSON.stringify(STATES)}, FPS = ${FPS};
try {
  const moves = await loadMoves();
  if (document.fonts) await document.fonts.ready;
  const meta = {};
  for (const st of STATES) {
    const host = document.getElementById("host");
    host.innerHTML = '<sf-critter3d name="${NAME}" mood="' + st + '" size="${SIZE}"></sf-critter3d>';
    const el = host.firstChild;
    let c; for (let k = 0; k < 400 && !(c = el._live); k++) await new Promise((r) => setTimeout(r, 25));
    if (!c) throw new Error("no live critter for " + st);
    const clipName = el.dataset.move;
    if (!clipName) throw new Error(st + " plays no clip");
    const clip = moves.clips[clipName], n = clip.n - 1; // the last frame is the first again
    const W = c.canvas.width, H = c.canvas.height, shots = [];
    let x0 = W, x1 = -1, y0 = H, y1 = -1;
    for (let i = 0; i < n; i++) {
      c.draw(0, i / clip.fps);
      const d = c.g.getImageData(0, 0, W, H); shots.push(d);
      for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) if (d.data[(y * W + x) * 4 + 3] > 4) {
        if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y; }
    }
    x0 = Math.max(0, x0 - 2); y0 = Math.max(0, y0 - 2); x1 = Math.min(W - 1, x1 + 2); y1 = Math.min(H - 1, y1 + 2);
    const cw = x1 - x0 + 1, ch = y1 - y0 + 1, cv = document.createElement("canvas"); cv.width = cw; cv.height = ch;
    const g = cv.getContext("2d");
    for (let i = 0; i < shots.length; i++) {
      g.clearRect(0, 0, cw, ch); g.putImageData(shots[i], -x0, -y0);
      await post("/frame?state=" + st + "&i=" + i, cv.toDataURL("image/png").split(",")[1]);
    }
    // the standing critter's box (what the layout sizes to), in the cropped frame's pixels
    const dpr = W / parseFloat(c.canvas.style.width);
    const left = -parseFloat(c.canvas.style.left) * dpr - x0, top = -parseFloat(c.canvas.style.top) * dpr - y0;
    meta[st] = { clip: clipName, frames: n, w: cw, h: ch, restLeft: left, restTop: top, restW: c.box.w * dpr, restH: c.box.h * dpr };
    await post("/log", st + " " + clipName + " " + n + " frames");
  }
  await post("/meta", JSON.stringify(meta));
  await post("/done", "ok");
} catch (e) { await post("/done", String(e && e.stack || e)); }
</script>`;
}

function dartManifest(meta, ref) {
  const r = (v) => Math.round(v * 10) / 10;
  const rows = STATES.map((st) => { const m = meta[st];
    return `  '${st}': CritterClip(\n    asset: 'assets/critter/${st}.webp',\n    still: 'assets/critter/${st}.png',\n    move: '${m.clip}',\n` +
      `    width: ${m.w},\n    height: ${m.h},\n    rest: Rect.fromLTWH(${r(m.restLeft)}, ${r(m.restTop)}, ${r(m.restW)}, ${r(m.restH)}),\n  ),`; }).join("\n");
  return `// GENERATED by tool/state_critters.mjs from stagfoo-design ${ref}. Do not edit; re-run the tool.
import 'dart:ui';

/// One state's rendered 3D critter animation (a looping transparent WebP) and its still.
class CritterClip {
  const CritterClip({
    required this.asset,
    required this.still,
    required this.move,
    required this.width,
    required this.height,
    required this.rest,
  });

  final String asset;
  final String still;

  /// The mocap clip it plays (tokens.json "stateMoves").
  final String move;

  /// The frame's size in pixels.
  final int width;
  final int height;

  /// Where the standing critter's box sits in the frame, in pixels: the layout sizes to it, and the
  /// rest of the frame (room for the move) hangs over its edges, as on the web.
  final Rect rest;
}

/// MP3 Sorter's states, as rendered.
const critterClips = <String, CritterClip>{
${rows}
};
`;
}
