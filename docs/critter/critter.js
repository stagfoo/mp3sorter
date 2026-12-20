// Stack Critters as flat 2D stickers: mascots, empty states, error pages.
//
// The gene (makeGene) is the same seeded generator as Stack Critters 3D
// (stagfoo-pico-games/shared/island/src/render/critter.js), so a seed gives the
// same stack of shapes and colours here, in the 3D games and in the Flutter
// package (lib/src/critter.dart, kept in step by test/critter_test.dart).
//
//   import { critterSVG } from "./critter.js";
//   el.innerHTML = critterSVG({ name: "otxto", mood: "error", size: 140 });
//   // or the custom element:  <sf-critter name="otxto" mood="error" say="oh no"></sf-critter>
//
// critterSVG is pure (no DOM), so it also runs in a Worker / server render.
import { CRITTER, MASCOTS, SHAPES, FACE_PARTS, KAOMOJI, hash, kaomoji } from "./sf.js";

const PAL = CRITTER.palette.map((h) => parseInt(h.slice(1), 16));
const FACES = CRITTER.faces;
const TYPES = ["dome", "bowl", "ellipse", "rect", "cyl", "hex", "kite", "scallop", "star", "trap"];
const HR = { dome: [22, 38], bowl: [16, 26], ellipse: [26, 44], rect: [22, 40], hex: [18, 30], kite: [28, 44], scallop: [26, 40], star: [34, 48], cyl: [18, 34], trap: [18, 28], ball: [12, 22] };
const TOPPERS = ["ball", "dome", "bowl", "kite"];
// ---- extra shapes (crescent, acorn, cloud, thistle): pickable, never drawn at random, so every seed keeps its critter
const EXTRA_TYPES = ["crescent", "acorn", "cloud", "thistle"], EXTRA_HR = { crescent: [18, 30], acorn: [14, 24], cloud: [24, 38], thistle: [30, 46] };
// ---- shapes made in the shape builder (sf.js SHAPES, from web/shapes/*.json): extra shapes too, their height from their
// proportions; one named after a built-in shape (scallop) replaces how it looks and keeps its place and heights, so seeds keep theirs
for (const [k, S] of Object.entries(SHAPES)) { if (TYPES.includes(k)) continue; EXTRA_TYPES.push(k); EXTRA_HR[k] = [Math.max(8, Math.round(S.aspect * 20)), Math.min(60, Math.round(S.aspect * 64))]; }
// fit points [x, y] into a W x H box, centred on x = 0, base at y = 0
const fitBox = (P, W, H) => { const xs = P.map((p) => p[0]), ys = P.map((p) => p[1]), x0 = Math.min(...xs), x1 = Math.max(...xs), y0 = Math.min(...ys), y1 = Math.max(...ys);
  return P.map(([x, y]) => [(x - (x0 + x1) / 2) / (x1 - x0) * W, (y - y0) / (y1 - y0) * H]); };
// crescent moon lying on its back, horns up, round tips
function crescentPts(W, H) {
  const P = [], arc = (cx, cy, rx, ry, a0, a1, n) => { for (let i = 0; i <= n; i++) { const a = a0 + (a1 - a0) * i / n; P.push([cx + rx * Math.cos(a), cy + ry * Math.sin(a)]); } };
  arc(0, 0.97, 0.5, 0.97, Math.PI, 2 * Math.PI, 18); arc(0.44, 0.97, 0.06, 0.06, 0, Math.PI, 5);
  arc(0, 0.97, 0.38, 0.68, 2 * Math.PI, Math.PI, 14); arc(-0.44, 0.97, 0.06, 0.06, 0, Math.PI, 5);
  return fitBox(P, W, H);
}
// simple cloud: three round puffs, flat underneath
function cloudPts(W, H) {
  const C = [[-0.22, 0.38], [0.22, 0.38], [0, 0.68]], r = 0.28, o = [0, 0.48], P = [], n = 56;
  for (let i = 0; i < n; i++) {
    const a = i / n * Math.PI * 2, d = [Math.cos(a), Math.sin(a)];
    let t = 0;
    for (const c of C) { const ox = o[0] - c[0], oy = o[1] - c[1], b = -(ox * d[0] + oy * d[1]), q = b * b - (ox * ox + oy * oy - r * r); if (q >= 0) t = Math.max(t, b + Math.sqrt(q)); }
    let x = o[0] + d[0] * t, y = o[1] + d[1] * t;
    if (y < 0.2) { const s = (0.2 - o[1]) / d[1]; x = o[0] + d[0] * s; y = 0.2; }
    P.push([x, y]);
  }
  return fitBox(P, W, H);
}
// a builder shape, side on: one outline around its parts (each the outline of its own shape), traced by rays from inside
function shapePts(S, W, H) {
  const polys = S.parts.map((q) => outline(q.type, q.w * W, q.h * H).map(([x, y]) => [x + q.x * W, y + (q.y - q.h / 2) * H]));
  const ox = 0, oy = H * 0.45, P = [], n = 120;
  for (let i = 0; i < n; i++) {
    const a = i / n * Math.PI * 2, dx = Math.cos(a), dy = Math.sin(a);
    let t = 0;
    for (const pl of polys) for (let k = 0; k < pl.length; k++) {
      const [x1, y1] = pl[k], [x2, y2] = pl[(k + 1) % pl.length], ex = x2 - x1, ey = y2 - y1, den = dx * ey - dy * ex;
      if (Math.abs(den) < 1e-9) continue;
      const tt = ((x1 - ox) * ey - (y1 - oy) * ex) / den, u = ((x1 - ox) * dy - (y1 - oy) * dx) / den;
      if (tt > 0 && u >= 0 && u <= 1) t = Math.max(t, tt);
    }
    if (t) P.push([ox + dx * t, oy + dy * t]);
  }
  return fitBox(P, W, H);
}
// thistle head, side on: a round bloom with short spikes all round (no collar, no stem)
function thistlePts(W, H) {
  const P = [], n = 28;
  for (let i = 0; i < n; i++) { const a = i / n * Math.PI * 2, r = i % 2 ? 0.5 : 0.41; P.push([Math.cos(a) * r, 0.5 + Math.sin(a) * r]); }
  return fitBox(P, W, H);
}
// acorn cap, half profile for turning: a little hollow underneath, an overhanging lip, a domed cap, a stem
const acornHalf = (W, H) => [[0, 0.16], [0.3, 0.06], [0.5, 0], [0.52, 0.1], [0.48, 0.32], [0.36, 0.55], [0.2, 0.68], [0.09, 0.72], [0.07, 0.73], [0.07, 0.97], [0.05, 1], [0, 1]]
  .map(([x, y]) => [x / 0.52 * W / 2, y * H]);
Object.assign(HR, EXTRA_HR);
/** The shapes a stack part and a hat can be, with names (for the mascot maker's part swapper). */
export const PART_SHAPES = [...TYPES, "ball", ...EXTRA_TYPES], HAT_SHAPES = [...TOPPERS, ...EXTRA_TYPES], SHAPE_HEIGHTS = HR;
export const SHAPE_LABEL = { dome: "Dome", bowl: "Bowl", ellipse: "Ellipse", rect: "Block", cyl: "Cylinder", hex: "Gem", kite: "Kite",
  scallop: "Scallop", star: "Star", trap: "Cup", ball: "Ball", crescent: "Crescent", acorn: "Acorn cap", cloud: "Cloud", thistle: "Thistle",
  ...Object.fromEntries(Object.entries(SHAPES).map(([k, S]) => [k, S.label])) };
/** Adds shapes made in the shape builder while the page runs ({type: fitted}, as sf.js SHAPES): the shape library
 *  (tk-caf7). A type already known is left alone, so no seed's critter changes under it. Returns the types added. */
export function addShapes(map) {
  const added = [];
  for (const [k, S] of Object.entries(map || {})) {
    if (!S || !Array.isArray(S.parts) || !S.parts.length || !(S.aspect > 0) || SHAPES[k] || HR[k] || !/^[a-z0-9-]{1,40}$/.test(k)) continue;
    SHAPES[k] = S; EXTRA_TYPES.push(k); PART_SHAPES.push(k); HAT_SHAPES.push(k);
    HR[k] = [Math.max(8, Math.round(S.aspect * 20)), Math.min(60, Math.round(S.aspect * 64))];
    SHAPE_LABEL[k] = S.label || k; added.push(k);
  }
  return added;
}
/** The shape library's address: design/api/shapes beside this file on stagfoo.com/design (the subsites Worker, D1),
 *  /api/shapes under tool/serve.mjs. */
export const SHAPE_LIBRARY = new URL("./api/shapes", import.meta.url).href;
/** Fetches the library's shapes and adds them (addShapes). Quiet where there is no library; gives up after 8 s (a cold Worker + D1 from Australia takes about 1 s). */
export async function loadShapeLibrary(url = SHAPE_LIBRARY) {
  try {
    const r = await fetch(url, { credentials: "same-origin", signal: AbortSignal.timeout(8000) });
    if (!r.ok) return [];
    const j = await r.json();
    return addShapes(j.shapes);
  } catch { return []; }
}
// In a page on the web, the library's shapes are in before anything is drawn: a gene that uses one would otherwise be
// sanitized to an ellipse. Node scripts and file:// pages skip it.
if (/^https?:$/.test(new URL(import.meta.url).protocol) && typeof fetch === "function") await loadShapeLibrary();

/** Swaps one piece's shape (parts[i], or "top" for the hat), keeping its colour and width and
 *  bringing its height into the new shape's usual range. Returns a new gene. */
export function swapShape(gene, key, type) {
  const g = JSON.parse(JSON.stringify(gene));
  const p = key === "top" ? g.topper : g.parts[+key];
  if (!p) return g;
  const [lo, hi] = HR[type];
  p.type = type;
  p.h = key === "top" && type === "ball" ? p.w : +clamp(p.h, lo, hi).toFixed(1);
  if (SHAPES[type]) { p.color = SHAPES[type].color; p.h = +clamp(p.w * SHAPES[type].aspect, lo, 60).toFixed(1); } // as made: its colour and proportions
  if (type === "thistle") { p.color = PAL[2]; p.h = +clamp(p.w * 1.1, lo, 60).toFixed(1); } // a thistle blooms purple, about as tall as it is wide
  return g;
}
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

export function rng(s) {
  let a = s >>> 0;
  return () => {
    a |= 0; a = (a + 0x6D2B79F5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** The seeded gene, identical to Stack Critters 3D's makeGene. */
export function makeGene(seed) {
  const r = rng(seed), rr = (a, b) => a + r() * (b - a), pick = (a) => a[(r() * a.length) | 0];
  const cols = PAL.slice();
  for (let i = cols.length - 1; i > 0; i--) { const j = (r() * (i + 1)) | 0; [cols[i], cols[j]] = [cols[j], cols[i]]; }
  const n = 2 + (r() < 0.45 ? 1 : 0), parts = [];
  for (let i = 0; i < n; i++) {
    const type = pick(TYPES), w = rr(36, 66), h = rr(...HR[type]);
    const spin = r() < 0.35 ? Math.round(rr(-45, 45)) : 0, tilt = r() < 0.3 ? Math.round(rr(-14, 14)) : 0;
    parts.push({ type, w: +w.toFixed(1), h: +h.toFixed(1), color: cols[i], rotY: spin, tilt });
  }
  const cand = parts.map((p, i) => i).filter((i) => parts[i].h >= 22 && parts[i].w >= 34);
  const faceIdx = cand.length ? (r() < 0.6 ? cand[cand.length - 1] : pick(cand))
    : parts.reduce((m, p, i, a) => (p.h * p.w > a[m].h * a[m].w ? i : m), 0);
  const armPart = faceIdx > 0 && r() < 0.5 ? faceIdx - 1 : faceIdx;
  let topper = null;
  if (r() < 0.55) { const type = pick(TOPPERS), w = rr(12, 22); topper = { type, w: +w.toFixed(1), h: +(type === "ball" ? w : rr(8, 14)).toFixed(1), color: cols[n] }; }
  const legLen = +rr(16, 30).toFixed(1), armLen = +rr(15, 24).toFixed(1);
  return { seed, parts, topper, faceIdx, armPart, legLen, armLen, face: pick(FACES), arms: true };
}

/** part.gap: the space between a piece and the one below it (the legs, for the first), in px: + lifts it off, - sinks it in.
 *  Optional, default 0; it travels with its piece when the stack is reordered. gene.headY is the same for the hat. */
export const GAP = [-12, 12];
export const gapOf = (p) => clamp(+(p && p.gap) || 0, GAP[0], GAP[1]);
export const headYOf = (gene) => clamp(+(gene && gene.headY) || 0, GAP[0], GAP[1]);
/** gene.faceY: the face moved up (+) or down (-) on its piece, in px. Optional, default 0. */
export const FACE_Y = [-10, 10];
/** gene.faceScale: the face drawn bigger or smaller, 0.8-2.2x (Sticker studio's range). Optional, default 1. */
export const FACE_SCALE = [0.8, 2.2];
export const faceScaleOf = (gene) => clamp(+(gene && gene.faceScale) || 1, FACE_SCALE[0], FACE_SCALE[1]);
/** No cap on the stack worth the name: pieces past the third ride the top spine bone. This only stops runaway links. */
export const MAX_PARTS = 16;
/** Where the arms join a piece, as a fraction of its height; the acorn's sit lower, under the cap's rim, with its face; the thistle's at its bloom. */
export const ARM_AT = { acorn: 0.32, thistle: 0.5 };
export const faceYOf = (gene) => clamp(+(gene && gene.faceY) || 0, FACE_Y[0], FACE_Y[1]);

/** Fills in anything missing from a stored gene (a pin or a link) and clamps the numbers. */
export function sanitizeGene(g) {
  const d = makeGene((g && g.seed) || 1), o = Object.assign({}, d, g || {});
  o.parts = (Array.isArray(o.parts) && o.parts.length ? o.parts : d.parts).slice(0, MAX_PARTS).map((p) => ({
    type: PART_SHAPES.includes(p.type) ? p.type : "ellipse", w: clamp(+p.w || 40, 8, 90), h: clamp(+p.h || 30, 8, 60),
    rotY: clamp(+p.rotY || 0, -180, 180), tilt: clamp(+p.tilt || 0, -35, 35), color: Number.isFinite(+p.color) ? +p.color : PAL[0], ...(gapOf(p) ? { gap: gapOf(p) } : {}) }));
  if (headYOf(o)) o.headY = headYOf(o); else delete o.headY;
  if (o.topper && !HAT_SHAPES.includes(o.topper.type)) o.topper = null;
  o.faceIdx = clamp(o.faceIdx | 0, 0, o.parts.length - 1); o.armPart = clamp(o.armPart | 0, 0, o.parts.length - 1);
  o.legLen = clamp(+o.legLen || 22, 8, 44); o.armLen = clamp(+o.armLen || 18, 8, 36);
  if (typeof o.face !== "string") o.face = FACES[0];
  if (faceYOf(o)) o.faceY = faceYOf(o); else delete o.faceY;
  if (faceScaleOf(o) !== 1) o.faceScale = faceScaleOf(o); else delete o.faceScale;
  if (o.outline !== false) delete o.outline; // outline: false drops the sticker rim (critter3d.js); kept only when off
  return o;
}

/** An app's mascot: its pin from tokens.json if it has one, otherwise generated from its name. */
export function mascotGene(name) {
  const pin = MASCOTS[name];
  if (!pin) return makeGene(seedOf(name));
  const g = pin.gene ? sanitizeGene(pin.gene) : makeGene(pin.seed);
  return pin.face ? { ...g, face: pin.face } : g;
}

/** Seed for a name: the same name always gives the same critter. */
export const seedOf = (name) => hash(name) % 999999 + 1;

// ---------------------------------------------------------------- shapes (y up, base at 0, centred on x = 0)
function half(type, W, H) {
  const P = [], arc = (n, f) => { for (let i = 0; i <= n; i++) P.push(f(i / n)); };
  switch (type) {
    case "dome": P.push([0, 0]); arc(10, (t) => [W / 2 * Math.cos(t * Math.PI / 2), H * Math.sin(t * Math.PI / 2)]); return P;
    case "bowl": arc(10, (t) => { const a = -Math.PI / 2 + t * Math.PI / 2; return [W / 2 * Math.cos(a), H * (1 + Math.sin(a))]; }); P.push([0, H]); return P;
    case "cyl": return [[0, 0], [W / 2, 0], [W / 2, H], [0, H]];
    case "ellipse": case "ball": arc(14, (t) => { const a = -Math.PI / 2 + t * Math.PI; return [W / 2 * Math.cos(a), H / 2 + H / 2 * Math.sin(a)]; }); return P;
    case "kite": return [[0, 0], [0.26 * W, 0], [W / 2, 0.58 * H], [0, H]];
    case "trap": return [[0, 0], [0.3 * W, 0], [W / 2, H], [0, H]];
    case "hex": return [[0, 0], [0.3 * W, 0], [W / 2, H / 2], [0.3 * W, H], [0, H]];
    case "acorn": return acornHalf(W, H);
  }
  return null;
}
export function outline(type, W, H) {
  const P = half(type, W, H);
  if (P) return [...P.map(([x, y]) => [x, y]), ...P.slice().reverse().map(([x, y]) => [-x, y])];
  if (type === "rect") return [[-W / 2, 0], [W / 2, 0], [W / 2, H], [-W / 2, H]];
  if (type === "crescent") return crescentPts(W, H);
  if (type === "cloud") return cloudPts(W, H);
  if (type === "thistle") return thistlePts(W, H);
  if (SHAPES[type]) return shapePts(SHAPES[type], W, H);
  if (type === "scallop") {
    const out = [[-W / 2, 0], [W / 2, 0], [W / 2, H * 0.78]], n = 4, bw = W / n, r = bw / 2;
    for (let b = 0; b < n; b++) {
      const cx = W / 2 - r - b * bw;
      for (let k = 0; k <= 6; k++) { const a = (k / 6) * Math.PI; out.push([cx + r * Math.cos(a), H * 0.78 + (H * 0.22) * Math.sin(a)]); }
    }
    return out;
  }
  // star
  const out = [];
  for (let i = 0; i < 10; i++) {
    const a = Math.PI / 2 + (i * Math.PI) / 5, k = i % 2 ? 0.5 : 1;
    out.push([Math.cos(a) * (W / 2) * k, H / 2 + Math.sin(a) * (H / 2) * k]);
  }
  return out;
}
const rot = (pts, deg, cx, cy) => {
  if (!deg) return pts;
  const a = (-deg * Math.PI) / 180, c = Math.cos(a), s = Math.sin(a);
  return pts.map(([x, y]) => [cx + (x - cx) * c - (y - cy) * s, cy + (x - cx) * s + (y - cy) * c]);
};
// widest |x| of a polygon at height y
function halfWidthAt(pts, y) {
  let best = 0;
  for (let i = 0; i < pts.length; i++) {
    const [x1, y1] = pts[i], [x2, y2] = pts[(i + 1) % pts.length];
    if ((y >= y1 && y <= y2) || (y <= y1 && y >= y2)) {
      const t = Math.abs(y2 - y1) < 1e-9 ? 0 : (y - y1) / (y2 - y1);
      best = Math.max(best, Math.abs(x1 + (x2 - x1) * t));
    }
  }
  return best;
}

/**
 * Gene -> flat drawing: { polys: [{pts, color}], limbs: [{pts}], dots: [{x, y, rx, ry}], face, box }.
 * All in critter units, y up. Both renderers (SVG here, Canvas in Flutter) draw exactly this.
 * pose: "rest" | "up" (cheer) | "down" (droop).
 */
// A shape's named join point (made in the shape builder: where a child attaches), in px from the part's base and
// centre line: {x, y, z, rot} or null. The stack reads three names: "legs" (the legs hang from here, mirrored, and the
// part drops so it sits on them: pants), "arms" (the shoulder, mirrored) and "top" (the next part sits here).
export function joinOf(p, name) {
  const j = SHAPES[p?.type]?.joins?.[name];
  return j ? { x: j.x * p.w, y: j.y * p.h, z: (j.z || 0) * p.w, rot: j.rot || [0, 0, 0] } : null;
}
// where the legs and the stack start: the hip offset and how far the bottom part drops onto the legs (px)
export function legJoin(gene) {
  const j = joinOf(gene.parts[0], "legs");
  return j ? { hipHalf: Math.max(Math.abs(j.x), 1.5), drop: Math.max(0, j.y) } : { hipHalf: clamp(gene.parts[0].w * 0.4, 10, 22) * 0.45, drop: 0 };
}
// where the next part sits on this one, from its base (px)
export const nextAt = (p) => { const j = joinOf(p, "top"); return j ? j.y : p.h - 1; };

export function layout(gene, pose = "rest") {
  const footR = 4, hip0 = footR + gene.legLen;
  const { hipHalf, drop } = legJoin(gene);
  const polys = [], limbs = [], dots = [];
  let y = hip0 - drop;
  const placed = gene.parts.map((p) => {
    y += gapOf(p);
    const pts = rot(outline(p.type, p.w, p.h), p.tilt, 0, p.h / 2).map(([x, yy]) => [x, yy + y]);
    const L = { p, base: y, pts };
    y += nextAt(p);
    return L;
  });
  const bodyTop = y + 1;
  // legs + feet
  for (const s of [-1, 1]) {
    limbs.push({ pts: [[s * hipHalf, hip0 + 3], [s * hipHalf, footR + 1]] });
    dots.push({ x: s * (hipHalf + 1.5), y: footR, rx: 4.6, ry: 3.6 });
  }
  // arms
  if (gene.arms) {
    const a = placed[gene.armPart], aj = joinOf(a.p, "arms"), al = gene.armLen / 2;
    const ay = a.base + (aj ? aj.y : a.p.h * (ARM_AT[a.p.type] ?? 0.45)), ax = aj ? Math.max(Math.abs(aj.x), 1) : Math.max(halfWidthAt(a.pts, ay) - 2, 4);
    const ang = { rest: -0.75, up: 0.85, down: -1.25 }[pose] ?? -0.75, bend = { rest: 0.35, up: 0.25, down: 0.15 }[pose] ?? 0.35;
    for (const s of [-1, 1]) {
      const ex = s * (ax + Math.cos(ang) * al), ey = ay + Math.sin(ang) * al;
      const hx = ex + s * Math.cos(ang + bend * (ang > 0 ? 1 : -1)) * al, hy = ey + Math.sin(ang + bend * (ang > 0 ? 1 : -1)) * al;
      limbs.push({ pts: [[s * ax, ay], [ex, ey], [hx, hy]] });
      dots.push({ x: hx, y: hy, rx: 3.4, ry: 3.4 });
    }
  }
  // topper, then the stack bottom-up so each piece sits over the one below
  if (gene.topper) {
    const t = gene.topper;
    polys.push({ pts: outline(t.type, t.w, t.h).map(([x, yy]) => [x, yy + bodyTop - 2 + headYOf(gene)]), color: t.color });
  }
  for (const L of placed) polys.push({ pts: L.pts, color: L.p.color });
  // face: a band across the face piece, following its tilt
  const fl = placed[gene.faceIdx], fp = fl.p;
  // a builder shape's face sits on its face part
  const fs = SHAPES[fp.type] && SHAPES[fp.type].parts[SHAPES[fp.type].face];
  const Wf = (fs ? Math.min(fs.w * fp.w * 0.84, fs.h * fp.h * 1.5) : Math.min(fp.w * 0.84, fp.h * 1.5)) * faceScaleOf(gene), Hf = Wf / 2;
  // where the face sits on its piece: a per-shape default (acorn: a little lower, under the cap's rim), plus gene.faceY (px, up)
  const dy = { dome: -0.18, bowl: 0.15, kite: -0.06, trap: 0.12, acorn: -0.12, thistle: 0 }[fp.type] || 0;
  const face = { x: fs ? fs.x * fp.w : 0, y: fl.base + fp.h * (fs ? fs.y : 0.5 + dy) + faceYOf(gene), w: Wf, h: Hf, tilt: fp.tilt, pivotY: fl.base + fp.h / 2,
    // light on the palette's dark part, and on any other dark colour a gene is given (palette colours are unchanged)
    color: CRITTER.darkParts.map((h) => parseInt(h.slice(1), 16)).includes(fp.color) || (0.299 * (fp.color >> 16 & 255) + 0.587 * (fp.color >> 8 & 255) + 0.114 * (fp.color & 255)) / 255 < 0.42 ? 0xffffff : 0x0d0d0d };
  if (fp.tilt) [[face.x, face.y]] = rot([[face.x, face.y]], fp.tilt, 0, face.pivotY);
  // bounds
  const all = [...polys.flatMap((p) => p.pts), ...limbs.flatMap((l) => l.pts), ...dots.map((d) => [d.x, d.y])];
  const pad = 6 + CRITTER.outlineWidth;
  const box = { x0: Math.min(...all.map((p) => p[0])) - pad, x1: Math.max(...all.map((p) => p[0])) + pad,
    y0: -pad / 2, y1: Math.max(...all.map((p) => p[1])) + pad };
  // rig: where each piece pivots, for motion()
  const rig = { hip0, hipHalf, footR, bases: placed.map((L) => L.base), heights: gene.parts.map((p) => p.h), bodyTop,
    topperBase: bodyTop - 2, shoulders: gene.arms ? limbs.slice(2).map((l) => l.pts[0]) : [],
    width: Math.max(...gene.parts.map((p) => p.w)) };
  return { polys, limbs, dots, face, box, rig };
}

// ---------------------------------------------------------------- procedural motion
// The critter framework's idea (Stack Critters: a spring per stack layer, planted feet,
// blinking faces) as a closed-form function of time, so every mascot moves from the same
// system with no frames to draw, and the Dart port (critter.dart motion()) can be checked
// against it number for number. Angles are degrees, counter-clockwise; lengths are critter
// units, y up.
const TAU = Math.PI * 2;
const r4 = (v) => Math.round(v * 1e4) / 1e4;
/**
 * The pose at time t (seconds) for a mood:
 *   lift / sx / sy   the stack rises off the hips and breathes (squash and stretch)
 *   sway[i]          each layer's lean relative to the one below: a lagged wave up the stack,
 *                    so the top follows through like a spring
 *   topper           the hat's extra lean; arm: arm swing (up is positive)
 *   hop / shift / root  whole-critter jump, side shake and rock about the feet
 *   blink            whether the face is mid-blink
 */
export function motion(gene, mood = "idle", t = 0, L = layout(gene, poseFor(mood))) {
  const n = gene.parts.length, ph = ((gene.seed >>> 0) % 997) / 997 * TAU;
  const slow = mood === "sleepy" || mood === "offline";
  const hopping = mood === "happy" || mood === "success";
  const P = slow ? 4 : mood === "loading" ? 1.1 : hopping ? 0.9 : 2.4, w = TAU / P;
  const R = L.rig;
  const m = { lift: 0, sx: 1, sy: 1, sway: new Array(n).fill(0), topper: 0, arm: 0, hop: 0, shift: 0, root: 0, blink: false };
  const wave = (amp, lag, k) => amp * Math.sin(w * t + ph - lag * k);
  if (hopping) {
    const u = ((t / P) % 1 + 1) % 1, up = Math.max(0, Math.sin(u * Math.PI * 1.4));
    const land = Math.max(0, Math.sin((u - 0.72) / 0.28 * Math.PI)) * (u > 0.72 ? 1 : 0);
    m.hop = 0.09 * R.bodyTop * up;
    m.sx = 1 + 0.05 * land - 0.03 * up; m.sy = 1 - 0.06 * land + 0.04 * up;
    for (let i = 0; i < n; i++) m.sway[i] = 2.2 * Math.sin(u * TAU - 0.9 * (i + 1));
    m.arm = 30 * up; m.topper = 6 * Math.sin(u * TAU - 0.9 * (n + 1));
  } else if (mood === "loading") {
    m.root = 4 * Math.sin(w * t + ph);
    for (let i = 0; i < n; i++) m.sway[i] = wave(2.4, 0.8, i + 1);
    m.topper = wave(5, 0.8, n + 1); m.arm = wave(8, 1.2, 1);
  } else {
    const amp = slow ? 0.5 : mood === "error" || mood === "sad" ? 0.7 : 1;
    const b = (Math.sin(w * t + ph) + 1) / 2;
    m.lift = 1.2 * amp * b; m.sx = 1 - 0.015 * amp * b; m.sy = 1 + 0.02 * amp * b;
    for (let i = 0; i < n; i++) m.sway[i] = wave(1.8 * amp, 0.9, i + 1);
    m.topper = wave(4 * amp, 0.9, n + 1); m.arm = wave(6 * amp, 1.2, 1);
    if (mood === "error" && t < 1) {
      const fade = 1 - t;
      m.shift = 0.06 * R.width * Math.sin(t * 4 * Math.PI) * fade;
      for (let i = 0; i < n; i++) m.sway[i] += 3 * Math.sin(t * 4 * Math.PI - 0.8 * (i + 1)) * fade;
    }
  }
  if (!slow) { const bp = ((t + ph) / 4.2) % 1; m.blink = bp > 0.93 && bp < 0.97; }
  for (const k of ["lift", "sx", "sy", "topper", "arm", "hop", "shift", "root"]) m[k] = r4(m[k]);
  m.sway = m.sway.map(r4);
  return m;
}

/**
 * The transforms for one frame, as ops in critter units (outermost first):
 * ["t", dx, dy] translate, ["r", deg, cx, cy] rotate, ["s", sx, sy, cx, cy] scale.
 * Keys: g (feet), p0..pN (stack layers), top (hat), a0/a1 (arms), face; plus legs: the leg
 * lines, which stretch from the planted feet to the lifted hips.
 */
export function rigFrame(gene, L, m) {
  const R = L.rig, g = [["t", m.shift, m.hop], ["r", m.root, 0, 0]], out = { g };
  let chain = [...g, ["t", 0, m.lift], ["s", m.sx, m.sy, 0, R.hip0]];
  R.bases.forEach((b, i) => { chain = [...chain, ["r", m.sway[i], 0, b]]; out["p" + i] = chain; });
  out.top = [...out["p" + (R.bases.length - 1)], ["r", m.topper, 0, R.topperBase]];
  R.shoulders.forEach(([x, y], k) => { out["a" + k] = [...out["p" + gene.armPart], ["r", (k ? 1 : -1) * m.arm, x, y]]; });
  out.face = [...out["p" + gene.faceIdx], ...(m.blink ? [["s", 1, 0.12, L.face.x, L.face.y]] : [])];
  // legs: feet stay where g puts them; hips rise with the lift
  out.legs = [-1, 1].map((sd) => [[sd * R.hipHalf, R.hip0 + 3 + m.lift], [sd * R.hipHalf, R.footR + 1]]);
  return out;
}


/** Which face a critter wears: an explicit kaomoji, a state's kaomoji, or its own. */
export function faceFor(gene, { mood, face, name = "" } = {}) {
  if (face) return face;
  if (mood && mood !== "idle") return kaomoji(mood, name || String(gene.seed));
  return gene.face;
}
export const poseFor = (mood) => (mood === "success" || mood === "happy" || mood === "surprised" ? "up"
  : mood === "error" || mood === "sad" || mood === "offline" || mood === "sleepy" ? "down" : "rest");

const hex = (c) => "#" + c.toString(16).padStart(6, "0");
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
const glyphs = (s) => Array.from(s.normalize("NFC")).filter((c) => !/\p{M}/u.test(c)).length;

// ---------------------------------------------------------------- faces as parts: eyes, mouth, cheeks
// A face stays one string everywhere (genes, pins, tokens, Flutter); these read it as parts and put parts back together,
// so eyes, mouths and cheeks can be mixed and talking swaps only the mouth (tokens.json "faceParts").
//   spaced: "eye mouth eye" (• ᴗ •), or "eye eye" with no mouth (^ ^)
//   tight:  [cheek] eye mouth eye [cheek], no spaces (˶ˆᗜˆ˵, ᵕ︵ᵕ): how faces with cheeks are written
// A face that reads as neither (^. .^, .✦ . ✦˖) is kept whole, { raw }: it can still be worn, not mixed.
const CHEEK_L = new Set(FACE_PARTS.cheeks.map((c) => c[0]).filter(Boolean)), CHEEK_R = new Set(FACE_PARTS.cheeks.map((c) => c[1]).filter(Boolean));
// characters with their combining marks (•̀ is one eye)
const clusters = (s) => { const out = []; for (const ch of Array.from(s.normalize("NFC"))) { if (out.length && /\p{M}/u.test(ch)) out[out.length - 1] += ch; else out.push(ch); } return out; };
const eyePair = (l, r) => (l === r ? l : l + " " + r);
/** A face string as { eyes ("•" or "left right"), mouth ("" for none), cheeks: [left, right], tight }, or { raw } if it doesn't split. */
export function parseFace(str) {
  const s = String(str ?? "").trim(), words = s.split(/\s+/), one = (w) => clusters(w).length === 1;
  if (words.length === 3 && words.every(one)) return { eyes: eyePair(words[0], words[2]), mouth: words[1], cheeks: ["", ""], tight: false };
  if (words.length === 2 && words.every(one)) return { eyes: eyePair(words[0], words[1]), mouth: "", cheeks: ["", ""], tight: false };
  if (words.length === 1) {
    let c = clusters(s), cl = "", cr = "";
    if (c.length >= 4 && CHEEK_L.has(c[0])) { cl = c[0]; c = c.slice(1); }
    if (c.length >= 4 && CHEEK_R.has(c[c.length - 1])) { cr = c[c.length - 1]; c = c.slice(0, -1); }
    if (c.length === 3) return { eyes: eyePair(c[0], c[2]), mouth: c[1], cheeks: [cl, cr], tight: true };
    if (c.length === 2 && !cl && !cr) return { eyes: eyePair(c[0], c[1]), mouth: "", cheeks: ["", ""], tight: true };
  }
  return { raw: s };
}
/** Parts back to a face string: spaced, or tight when it has cheeks (or was tight). */
export function composeFace({ eyes = "•", mouth = "", cheeks = ["", ""], tight = false, raw } = {}) {
  if (raw != null) return raw;
  const [l, r = l] = String(eyes).split(" "), [cl = "", cr = ""] = cheeks || [];
  if (tight || cl || cr) return cl + l + mouth + r + cr;
  return mouth ? `${l} ${mouth} ${r}` : `${l} ${r}`;
}
// a face that doesn't split still opens its mouth if it has one of these (none: it stays as it is, no stray " o")
const MOUTH_RE = new RegExp(`[${FACE_PARTS.mouths.filter((m) => m && !/[\w.~–_]/.test(m)).join("")}_]`);
const TALK = { wide: "O", open: "o", line: "_" };
/** The face with its mouth open (talking: "wide" | "open" | "line"); the eyes and cheeks stay. */
export function talkFace(face, shape = "open") {
  const p = parseFace(face), m = TALK[shape] || "_";
  if (p.raw != null) return MOUTH_RE.test(face) ? face.replace(MOUTH_RE, m) : face;
  return composeFace({ ...p, mouth: m });
}
/** Bonked: a little open mouth. */
export const hitFace = (face) => talkFace(face, "open");
/** Mid-blink: the eyes closed, the mouth and cheeks kept. */
export function blinkFace(face) {
  const p = parseFace(face);
  return p.raw != null ? "– –" : composeFace({ ...p, eyes: "–" });
}
/** Which mouth a letter takes: wide on a and o, open on e i u y, a line on the rest (as Sticker studio). */
export const mouthFor = (ch) => (/[aoáàâäóòôö]/i.test(ch) ? "wide" : /[eiuyéèêëíìîïúùûü]/i.test(ch) ? "open" : "line");
/** Talking, at time t (s): says `text` at `rate` letters a second, the mouth following the letters, then rests for a beat. */
export function talkAt(face, text, t, rate = 13) {
  const s = String(text || ""); if (!s) return face;
  const dur = s.length / rate, tt = t % (dur + 2.2);
  return tt >= dur ? face : talkFace(face, mouthFor(s[Math.floor(tt * rate)] || " "));
}
// every glyph a face may use without a warning: the parts, the faces in use, ASCII
const SAFE = new Set([...FACE_PARTS.eyes.flatMap((e) => e.split(" ")), ...FACE_PARTS.mouths, ...FACE_PARTS.cheeks.flat(),
  ...[...FACES, ...Object.values(KAOMOJI).flat()].flatMap((f) => clusters(f))].filter(Boolean));
/** The house rules for a face: { glyphs (spaces count, marks don't), issues: [..] }; no issues = fine. */
export function checkFace(face) {
  const s = String(face ?? ""), n = glyphs(s), issues = [];
  if (!s.trim()) issues.push("empty");
  if (n > 5) issues.push(`${n} characters: five at most (spaces count)`);
  if (/[()（）\[\]{}ʕʔ\\/╯╰ノヽﾉ]/.test(s)) issues.push("bare face only: no brackets or arms");
  const odd = [...new Set(clusters(s).filter((c) => c.trim() && !SAFE.has(c) && !/^[\x21-\x7e]$/.test(c)))];
  if (odd.length) issues.push(`not in the safe glyphs: ${odd.join(" ")}`);
  if (parseFace(s).raw != null) issues.push("doesn't split into eyes and mouth: it can't be mixed, and talks only if it has a known mouth");
  return { glyphs: n, issues };
}

/**
 * SVG markup for a critter.
 * opts: name | seed | gene, mood ("idle", "happy", "error", …), face (any kaomoji), size (px tall), title (a11y label),
 *       t (seconds: draw the procedural pose at that time; leave it out for the still rest pose)
 * Every piece carries data-k (its rig key), so animate() can move it frame by frame.
 */
export function critterSVG(opts = {}) {
  const gene = resolveGene(opts);
  const mood = opts.mood || "idle";
  const L = layout(gene, poseFor(mood));
  const face = faceFor(gene, { mood, face: opts.face, name: opts.name });
  const { x0, x1, y0, y1 } = L.box, W = x1 - x0, H = y1 - y0, size = opts.size || 120;
  const v = viewOf(L);
  const F = opts.t == null ? null : rigFrame(gene, L, motion(gene, mood, opts.t, L));
  const tf = (k) => { const tr = F ? svgTransform(F[k], v) : ""; return tr ? ` transform="${tr}"` : ""; };
  const legD = (i) => v.line(F ? F.legs[i] : L.limbs[i].pts);
  // limbs: 0,1 legs, 2,3 arms; dots: 0,1 feet, 2,3 hands
  const limbKey = (i) => (i < 2 ? "g" : "a" + (i - 2)), dotKey = limbKey;
  const polyKey = (i) => (gene.topper ? (i === 0 ? "top" : "p" + (i - 1)) : "p" + i);
  const ow = CRITTER.outlineWidth, ink = CRITTER.outline, limb = gene.limb != null && Number.isFinite(+gene.limb) ? hex(+gene.limb) : CRITTER.limb, round = 4, lw = 5;
  const limbD = (l, i) => (i < 2 ? legD(i) : v.line(l.pts));
  const back = [
    ...L.limbs.map((l, i) => `<path data-k="${limbKey(i)}"${i < 2 ? ` data-leg="${i}"` : ""}${tf(limbKey(i))} d="${limbD(l, i)}" fill="none" stroke="${ink}" stroke-width="${lw + ow * 2}" stroke-linecap="round" stroke-linejoin="round"/>`),
    ...L.dots.map((d, i) => `<ellipse data-k="${dotKey(i)}"${tf(dotKey(i))} cx="${v.X(d.x)}" cy="${v.Y(d.y)}" rx="${d.rx + ow}" ry="${d.ry + ow}" fill="${ink}"/>`),
    ...L.polys.map((p, i) => `<path data-k="${polyKey(i)}"${tf(polyKey(i))} d="${v.path(p.pts)}" fill="${ink}" stroke="${ink}" stroke-width="${round + ow * 2}" stroke-linejoin="round"/>`),
  ].join("");
  const limbsSvg = [
    ...L.limbs.map((l, i) => `<path data-k="${limbKey(i)}"${i < 2 ? ` data-leg="${i}"` : ""}${tf(limbKey(i))} d="${limbD(l, i)}" fill="none" stroke="${limb}" stroke-width="${lw}" stroke-linecap="round" stroke-linejoin="round"/>`),
    ...L.dots.map((d, i) => `<ellipse data-k="${dotKey(i)}"${tf(dotKey(i))} cx="${v.X(d.x)}" cy="${v.Y(d.y)}" rx="${d.rx}" ry="${d.ry}" fill="${limb}"/>`),
  ].join("");
  const body = L.polys.map((p, i) => `<path data-k="${polyKey(i)}"${tf(polyKey(i))} d="${v.path(p.pts)}" fill="${hex(p.color)}" stroke="${hex(p.color)}" stroke-width="${round}" stroke-linejoin="round"/>`).join("");
  const f = L.face, fs = +Math.min(f.h * 1.1, f.w * 2.1 / Math.max(3, glyphs(face))).toFixed(2);
  const faceSvg = `<g data-k="face"${tf("face")}><g${f.tilt ? ` transform="rotate(${f.tilt} ${v.X(0)} ${v.Y(f.pivotY)})"` : ""}>` +
    `<text x="${v.X(f.x)}" y="${v.Y(f.y)}" fill="${hex(f.color)}" font-size="${fs}" font-weight="900" text-anchor="middle" dominant-baseline="central" ` +
    `font-family="system-ui,-apple-system,'Segoe UI','Segoe UI Symbol','Noto Sans','Noto Sans Symbols 2','Noto Sans CJK JP',sans-serif">${esc(face)}</text></g></g>`;
  const label = opts.title ?? `critter ${face}`;
  return `<svg class="sf-critter-svg" data-mood="${esc(mood)}" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${+W.toFixed(2)} ${+H.toFixed(2)}" ` +
    `height="${size}" width="${+(size * W / H).toFixed(1)}" role="img" aria-label="${esc(label)}">` +
    `<g class="sf-critter-body">${back}${limbsSvg}${body}${faceSvg}</g></svg>`;
}

const resolveGene = (opts) => (opts.gene ? sanitizeGene(typeof opts.gene === "string" ? JSON.parse(opts.gene) : opts.gene)
  : opts.seed != null ? makeGene(opts.seed) : mascotGene(opts.name ?? "stagfoo"));

// critter units (y up) -> SVG user units (y down)
function viewOf(L) {
  const { x0, y1 } = L.box;
  const X = (x) => +(x - x0).toFixed(2), Y = (y) => +(y1 - y).toFixed(2);
  return { X, Y, path: (pts) => "M" + pts.map(([x, y]) => `${X(x)} ${Y(y)}`).join("L") + "Z",
    line: (pts) => "M" + pts.map(([x, y]) => `${X(x)} ${Y(y)}`).join("L") };
}
const n2 = (x) => +x.toFixed(3);
function svgTransform(ops, v) {
  return ops.map((o) => {
    if (o[0] === "t") return o[1] || o[2] ? `translate(${n2(o[1])} ${n2(-o[2])})` : "";
    if (o[0] === "r") return o[1] ? `rotate(${n2(-o[1])} ${v.X(o[2])} ${v.Y(o[3])})` : "";
    if (o[1] === 1 && o[2] === 1) return "";
    const cx = v.X(o[3]), cy = v.Y(o[4]);
    return `translate(${cx} ${cy}) scale(${n2(o[1])} ${n2(o[2])}) translate(${-cx} ${-cy})`;
  }).filter(Boolean).join(" ");
}

/**
 * Moves a rendered critter (an <svg> from critterSVG) procedurally until stop() is called.
 * Respects prefers-reduced-motion and pauses while off screen.
 */
export function animate(svg, opts = {}) {
  const gene = resolveGene(opts), mood = opts.mood || "idle", L = layout(gene, poseFor(mood)), v = viewOf(L);
  const els = [...svg.querySelectorAll("[data-k]")];
  let raf = 0, t0 = 0, visible = true, stopped = false;
  const reduce = typeof matchMedia === "function" ? matchMedia("(prefers-reduced-motion: reduce)") : null;
  const draw = (t) => {
    const F = rigFrame(gene, L, motion(gene, mood, t, L));
    for (const el of els) {
      const k = el.dataset.k;
      if (el.dataset.leg != null) el.setAttribute("d", v.line(F.legs[+el.dataset.leg]));
      const tr = svgTransform(F[k] || [], v);
      tr ? el.setAttribute("transform", tr) : el.removeAttribute("transform");
    }
  };
  const tick = (now) => {
    raf = 0;
    if (stopped) return;
    if (!t0) t0 = now;
    draw((now - t0) / 1000);
    if (visible && !(reduce && reduce.matches)) raf = requestAnimationFrame(tick);
  };
  const start = () => { if (!raf && !stopped && visible && !(reduce && reduce.matches)) raf = requestAnimationFrame(tick); };
  const io = typeof IntersectionObserver === "function"
    ? new IntersectionObserver(([e]) => { visible = e.isIntersecting; start(); }) : null;
  io && io.observe(svg);
  const onReduce = () => (reduce.matches ? draw(0) : start());
  reduce && reduce.addEventListener?.("change", onReduce);
  start();
  return { stop() { stopped = true; if (raf) cancelAnimationFrame(raf); io && io.disconnect(); reduce && reduce.removeEventListener?.("change", onReduce); } };
}

// ---------------------------------------------------------------- <sf-critter>
// Attributes: name | seed | gene (JSON), mood, face, size, say (speech bubble), still (no idle motion)
if (typeof customElements !== "undefined" && !customElements.get("sf-critter")) {
  customElements.define("sf-critter", class extends HTMLElement {
    static observedAttributes = ["gene", "name", "seed", "mood", "face", "size", "say", "still"];
    connectedCallback() { this.render(); }
    disconnectedCallback() { this.anim?.stop(); this.anim = null; }
    attributeChangedCallback() { if (this.isConnected) this.render(); }
    render() {
      const a = (k) => this.getAttribute(k);
      const seed = a("seed") != null ? +a("seed") : undefined;
      let gene; try { gene = a("gene") ? JSON.parse(a("gene")) : undefined; } catch { gene = undefined; }
      const opts = { name: a("name") ?? undefined, seed, gene, mood: a("mood") || "idle", face: a("face") || undefined,
        size: +(a("size") || 120), title: a("say") || undefined };
      this.anim?.stop(); this.anim = null;
      this.innerHTML = (a("say") ? `<span class="sf-bubble">${esc(a("say"))}</span>` : "") + critterSVG(opts);
      this.classList.toggle("sf-still", this.hasAttribute("still"));
      if (!this.hasAttribute("still")) this.anim = animate(this.querySelector("svg"), opts);
    }
  });
}
