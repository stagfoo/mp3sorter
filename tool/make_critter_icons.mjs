#!/usr/bin/env node
// MP3 Sorter's icons, from its pinned critter (stagfoo-design tokens.json
// mascots.mp3sorter, seed 981744), on the night surface #1E1E2A.
// Since 27 Dec 2026 (tk-c848) the master is the shelf-wide sitting pose Al chose
// ("default sitting-down thinking pose for all shelf mascots"), made in
// stagfoo-design by `BG=#1E1E2A node tool/shelf-icons.mjs mp3sorter` and copied
// to assets/icon/mp3sorter-icon-1024.png; rerun this with --from-png to cut the sizes.
// The critter is the 3D one (stagfoo-design web/critter3d.js critterPNG, at
// the commit pubspec.yaml pins), rendered in headless Chrome: Al's rule is
// that product critters are always the 3D version (tk-ab66, 23 Dec).
// Generated, not hand-made: if Al approves a Sticker studio icon instead,
// replace assets/icon/mp3sorter-icon-1024.png and rerun with --from-png.
//
//   node tool/make_critter_icons.mjs ../stagfoo-design        (needs google-chrome + magick)
//
// Writes the legacy launcher icons, the adaptive foreground/background
// layers (API 26+), docs/play/icon-512.png and docs/icon.png. No mask: the
// launcher and Play apply their own.
import { execFileSync, spawn } from "node:child_process";
import { createServer } from "node:http";
import { mkdirSync, writeFileSync, readFileSync, rmSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve, dirname, extname } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const design = resolve(args.find((a) => !a.startsWith("--")) || join(root, "../stagfoo-design"));
const BG = "#1E1E2A";
const master = join(root, "assets/icon/mp3sorter-icon-1024.png");
const tmp = join(tmpdir(), `mp3sorter-icons-${process.pid}`);
mkdirSync(tmp, { recursive: true });
mkdirSync(dirname(master), { recursive: true });
const magick = (...a) => execFileSync("magick", a, { stdio: "inherit" });

// The critter alone, transparent, big.
const critter = join(tmp, "critter.png");
if (!args.includes("--from-png")) {
  writeFileSync(critter, await render3d());
  // The master: the critter filling ~74% of a solid square.
  magick("-size", "1024x1024", `xc:${BG}`, "(", critter, "-trim", "+repage", "-resize", "760x760", ")",
    "-gravity", "center", "-composite", "-alpha", "off", master);
}
if (!existsSync(master)) throw new Error(`no ${master}`);

const res = join(root, "android/app/src/main/res");
const dens = { mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 };
for (const [d, s] of Object.entries(dens)) {
  const dir = join(res, `mipmap-${d}`);
  mkdirSync(dir, { recursive: true });
  magick(master, "-resize", `${48 * s}x${48 * s}`, join(dir, "ic_launcher.png"));
  // Adaptive: a 108dp canvas; the whole square in the central 72dp the launcher shows.
  const c = 108 * s, inner = 72 * s;
  magick("-size", `${c}x${c}`, "xc:none", "(", master, "-resize", `${inner}x${inner}`, ")",
    "-gravity", "center", "-composite", join(dir, "ic_launcher_foreground.png"));
  magick("-size", `${c}x${c}`, `xc:${BG}`, join(dir, "ic_launcher_background.png"));
}
mkdirSync(join(res, "mipmap-anydpi-v26"), { recursive: true });
writeFileSync(join(res, "mipmap-anydpi-v26/ic_launcher.xml"), `<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@mipmap/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
`);
mkdirSync(join(root, "docs/play"), { recursive: true });
magick(master, "-resize", "512x512", "-define", "png:color-type=6", join(root, "docs/play/icon-512.png"));
magick(master, "-resize", "192x192", join(root, "docs/icon.png"));
rmSync(tmp, { recursive: true, force: true });
console.log("icons written from", master);

/** The happy 3D critter as a transparent PNG, from the pinned stagfoo-design's own renderer. */
async function render3d() {
  const pub = readFileSync(join(root, "pubspec.yaml"), "utf8");
  const ref = pub.match(/stagfoo_design:[\s\S]*?ref:\s*(\S+)/)?.[1];
  if (!ref) throw new Error("no stagfoo_design ref in pubspec.yaml");
  try { execFileSync("git", ["-C", design, "cat-file", "-e", ref + "^{commit}"]); }
  catch { execFileSync("git", ["-C", design, "fetch", "-q", "origin"]); }
  execFileSync("sh", ["-c", `git -C "${design}" archive ${ref} web | tar -x -C "${tmp}"`]);
  const web = join(tmp, "web");
  writeFileSync(join(web, "icon.html"), `<!doctype html><meta charset="utf-8"><body style="margin:0">
<script type="module">
import { critterPNG } from "./critter3d.js";
const post = (p, b) => fetch(p, { method: "POST", body: b });
try {
  const { url } = await critterPNG({ name: "mp3sorter", mood: "happy", px: 900 });
  const img = new Image(); img.src = url; await img.decode();
  const c = document.createElement("canvas"); c.width = img.naturalWidth; c.height = img.naturalHeight;
  c.getContext("2d").drawImage(img, 0, 0);
  await post("/png", c.toDataURL("image/png").split(",")[1]);
} catch (e) { await post("/fail", String(e && e.stack || e)); }
</script>`);
  let finish;
  const done = new Promise((r) => (finish = r));
  const types = { ".html": "text/html", ".js": "text/javascript", ".json": "application/json" };
  const server = createServer((req, res) => {
    const u = new URL(req.url, "http://x");
    if (req.method === "POST") {
      const chunks = [];
      req.on("data", (c) => chunks.push(c));
      req.on("end", () => { finish([u.pathname, Buffer.concat(chunks).toString()]); res.end("ok"); });
      return;
    }
    try {
      const f = join(web, decodeURIComponent(u.pathname)), body = readFileSync(f);
      res.writeHead(200, { "content-type": types[extname(f)] || "application/octet-stream" });
      res.end(body);
    } catch { res.writeHead(404); res.end(); }
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const chrome = spawn("google-chrome", ["--headless=new", "--no-first-run", "--no-default-browser-check",
    `--user-data-dir=${join(tmp, "profile")}`, "--use-angle=swiftshader", "--enable-unsafe-swiftshader",
    "--window-size=900,900", `http://127.0.0.1:${server.address().port}/icon.html`], { stdio: "ignore" });
  const timer = setTimeout(() => finish(["/fail", "timeout"]), 3 * 60 * 1000);
  const [kind, body] = await done;
  clearTimeout(timer); chrome.kill(); server.close();
  if (kind !== "/png") throw new Error("3D render failed: " + body);
  console.log(`==> 3D critter from stagfoo-design ${ref}`);
  return Buffer.from(body, "base64");
}
