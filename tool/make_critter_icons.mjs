#!/usr/bin/env node
// MP3 Sorter's icons, from its pinned critter (stagfoo-design tokens.json
// mascots.mp3sorter, seed 981744), happy, on the night surface #1E1E2A.
// Generated, not hand-made: if Al approves a Sticker studio icon instead,
// replace assets/icon/mp3sorter-icon-1024.png and rerun with --from-png.
//
//   node tool/make_critter_icons.mjs ../stagfoo-design        (needs inkscape + magick)
//
// Writes the legacy launcher icons, the adaptive foreground/background
// layers (API 26+), docs/play/icon-512.png and docs/icon.png. No mask: the
// launcher and Play apply their own.
import { execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync, rmSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve, dirname } from "node:path";
import { pathToFileURL, fileURLToPath } from "node:url";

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
  const { critterSVG } = await import(pathToFileURL(join(design, "web/critter.js")).href);
  const svg = join(tmp, "critter.svg");
  writeFileSync(svg, critterSVG({ name: "mp3sorter", mood: "happy", size: 600 }));
  execFileSync("inkscape", [svg, "--export-type=png", `--export-filename=${critter}`, "--export-width=1024"], { stdio: "ignore" });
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
