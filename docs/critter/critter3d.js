// Stack Critters in 3D, as still images: mascots, state faces, the design page's critter views.
//
// The model is Stack Critters 3D's (stagfoo-pico-games/shared/island/builders/Stack Critters 3D.html,
// served at /design/stack-critters-3d): the same lathe and extrude pieces, rubber-hose limbs and
// wrapped kaomoji face, built by buildRig below, which is kept in step with the builder's.
// The gene comes from critter.js, so a name or seed gives the same critter as the 2D sticker,
// the 3D games and the Flutter package.
//
//   <sf-critter3d name="otxto" mood="error" size="96" say="oh no"></sf-critter3d>
//   import { critterPNG } from "./critter3d.js";  const url = await critterPNG({ name: "otxto", mood: "happy" });
//
// One WebGL context renders every critter on the page (a page full of WebGL canvases would run out of
// contexts), then each gets the sticker rim the 2D critters have. A critter that isn't `still` moves:
// every frame its rig's bones are posed from critter.js motion(gene, mood, t), the same procedural
// motion as the 2D stickers and the Flutter package (hop and squash, a lagged sway up the stack, the
// hat following through, arm swing, rocking, the error shake, blinking), rendered live into its own
// 2D canvas. `still` critters, and critterPNG, are single PNG renders. Three.js r128 comes from jsdelivr.
import * as THREE from "https://cdn.jsdelivr.net/npm/three@0.128.0/build/three.module.js";
import { CRITTER, STATE_MOVES, SHAPES } from "./sf.js";
import { addFill } from "./pattern3d.js";
import { makeGene, sanitizeGene, mascotGene, faceFor, poseFor, layout, motion, faceYOf, faceScaleOf, ARM_AT, blinkFace, talkAt, joinOf, legJoin, nextAt, gapOf, headYOf } from "./critter.js";

const DARK = CRITTER.darkParts.map((h) => parseInt(h.slice(1), 16));
const LIMB = parseInt(CRITTER.limb.slice(1), 16);
// the builder's default tuning
const TUNE = { round: 10, weight: 900, limb: 5, depth: 1, sides: 10 };
const K = 0.012; // metres per 2D pixel
const clamp = (v, a, b) => Math.max(a, Math.min(b, v)), lerp = (a, b, t) => a + (b - a) * t;
// a light face on dark parts: the palette's dark purple, and any other dark colour a gene is given (Thistledown's off-black)
const isDark = (c) => DARK.includes(c) || (0.299 * (c >> 16 & 255) + 0.587 * (c >> 8 & 255) + 0.114 * (c & 255)) / 255 < 0.42;
// gene.limb (optional, a colour) recolours the arms, legs and feet; otherwise CRITTER.limb
const limbOf = (gene) => (Number.isFinite(+gene.limb) && gene.limb !== null ? +gene.limb : LIMB);

// ---------------------------------------------------------------- shape profiles (as the builder)
// ---- extra shapes (crescent, acorn, cloud, thistle): pickable, never drawn at random, so every seed keeps its critter
const EXTRA_TYPES = ["crescent", "acorn", "cloud", "thistle"], EXTRA_HR = { crescent: [18, 30], acorn: [14, 24], cloud: [24, 38], thistle: [30, 46] };
// the thistle's bloom radius in its W x H box (the bloom fills it, centred); the dashes' colour
const thistleR = (w, h) => Math.min(w, h) * 0.5, THISTLE = { spike: 0xF3E9FF };
// facets in flat colours: each triangle a little lighter or darker by which way it faces, so an unlit icosphere still reads as cut
const FACET_L = new THREE.Vector3(-0.35, 0.75, 0.55).normalize();
function facetTint(g, c) {
  const nm = g.attributes.normal.array;
  for (let t = 0; t < nm.length; t += 9) { const f = 0.8 + 0.32 * Math.max(0, nm[t] * FACET_L.x + nm[t + 1] * FACET_L.y + nm[t + 2] * FACET_L.z); for (let k = t; k < t + 9; k++) c[k] = Math.min(1, c[k] * f); }
}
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
// acorn cap, half profile for turning: a little hollow underneath, an overhanging lip, a domed cap, a stem
const acornHalf = (W, H) => [[0, 0.16], [0.3, 0.06], [0.5, 0], [0.52, 0.1], [0.48, 0.32], [0.36, 0.55], [0.2, 0.68], [0.09, 0.72], [0.07, 0.73], [0.07, 0.97], [0.05, 1], [0, 1]]
  .map(([x, y]) => [x / 0.52 * W / 2, y * H]);

function roundOpen(P, r, steps = 3) {
  if (r <= 0) return P;
  const out = [P[0]];
  for (let i = 1; i < P.length - 1; i++) {
    const p0 = P[i - 1], p = P[i], p1 = P[i + 1];
    const d0 = Math.hypot(p0.x - p.x, p0.y - p.y) || 1, d1 = Math.hypot(p1.x - p.x, p1.y - p.y) || 1;
    const c = Math.min(r, d0 * 0.45, d1 * 0.45);
    const ax = p.x + (p0.x - p.x) / d0 * c, ay = p.y + (p0.y - p.y) / d0 * c, bx = p.x + (p1.x - p.x) / d1 * c, by = p.y + (p1.y - p.y) / d1 * c;
    for (let k = 0; k <= steps; k++) { const t = k / steps, u = 1 - t; out.push({ x: u * u * ax + 2 * u * t * p.x + t * t * bx, y: u * u * ay + 2 * u * t * p.y + t * t * by }); }
  }
  out.push(P[P.length - 1]); return out;
}
function profile(type, W, H, R) {
  const P = [], arc = (n, f) => { for (let i = 0; i <= n; i++) P.push(f(i / n)); };
  switch (type) {
    case "dome": P.push({ x: 0, y: 0 }); arc(10, (t) => ({ x: W / 2 * Math.cos(t * Math.PI / 2), y: H * Math.sin(t * Math.PI / 2) })); return roundOpen(P, R);
    case "bowl": arc(10, (t) => { const a = -Math.PI / 2 + t * Math.PI / 2; return { x: W / 2 * Math.cos(a), y: H * (1 + Math.sin(a)) }; }); P.push({ x: 0, y: H }); return roundOpen(P, R);
    case "cyl": return roundOpen([{ x: 0, y: 0 }, { x: W / 2, y: 0 }, { x: W / 2, y: H }, { x: 0, y: H }], R);
    case "ellipse": case "ball": arc(14, (t) => { const a = -Math.PI / 2 + t * Math.PI; return { x: W / 2 * Math.cos(a), y: H / 2 + H / 2 * Math.sin(a) }; }); return P;
    case "kite": return roundOpen([{ x: 0, y: 0 }, { x: 0.26 * W, y: 0 }, { x: W / 2, y: 0.58 * H }, { x: 0, y: H }], R);
    case "trap": return roundOpen([{ x: 0, y: 0 }, { x: 0.3 * W, y: 0 }, { x: W / 2, y: H }, { x: 0, y: H }], R);
    case "hex": return roundOpen([{ x: 0, y: 0 }, { x: 0.3 * W, y: 0 }, { x: W / 2, y: H / 2 }, { x: 0.3 * W, y: H }, { x: 0, y: H }], R * 0.6);
    case "acorn": return roundOpen(acornHalf(W, H).map(([x, y]) => ({ x, y })), R * 0.5);
  }
  return null;
}
const isTurned = (t) => t !== "rect" && t !== "scallop" && t !== "star" && t !== "crescent" && t !== "cloud" && t !== "thistle";
function radiusAt(P, y) {
  let best = 0;
  for (let i = 0; i < P.length - 1; i++) {
    const a = P[i], b = P[i + 1];
    if ((y >= a.y && y <= b.y) || (y <= a.y && y >= b.y)) { const t = Math.abs(b.y - a.y) < 1e-9 ? 0 : (y - a.y) / (b.y - a.y); best = Math.max(best, lerp(a.x, b.x, t)); }
  }
  return best;
}

// ---------------------------------------------------------------- the face decal texture
// halo (optional, a CSS colour): a thick rounded border behind the glyphs, in the colour of the piece the face is on,
// so a pattern on that piece (pattern3d.js) never runs through the eyes and mouth (tk-c2f1)
function faceCanvas(str, col, halo = null) {
  const cv = document.createElement("canvas"); cv.width = 512; cv.height = 256;
  const g = cv.getContext("2d");
  // the 2D critter's font stack, so the rarer glyphs in use (ᗜ ⩊ ㅁ ༝ ᎑) find a font here too
  const font = (px) => `${TUNE.weight} ${px}px system-ui,-apple-system,"Segoe UI","Segoe UI Symbol","Noto Sans","Noto Sans Symbols 2","Noto Sans CJK JP",sans-serif`;
  let fs = 170; g.font = font(fs);
  const w = g.measureText(str).width, room = halo ? 410 : 470; if (w > room) { fs = Math.floor(fs * room / w); g.font = font(fs); } // room for the halo's border
  g.textAlign = "center"; g.textBaseline = "middle";
  if (halo) {
    g.strokeStyle = halo; g.lineJoin = "round"; g.lineCap = "round"; g.lineWidth = Math.round(fs * 0.34);
    g.shadowColor = halo; g.shadowBlur = Math.round(fs * 0.12); g.strokeText(str, 256, 136); g.shadowBlur = 0; g.strokeText(str, 256, 136);
  }
  g.fillStyle = col; g.fillText(str, 256, 136);
  return cv;
}

// every piece is non-indexed with the same attributes, so merging is concatenation
// (the builder uses BufferGeometryUtils, whose r128 module build imports a bare "three")
function merge(geos) {
  const out = new THREE.BufferGeometry();
  for (const k of ["position", "normal", "color", "skinIndex", "skinWeight"]) {
    const first = geos[0].attributes[k]; if (!first) continue;
    const n = geos.reduce((t, g) => t + g.attributes[k].array.length, 0);
    const arr = new first.array.constructor(n); let o = 0;
    for (const g of geos) { arr.set(g.attributes[k].array, o); o += g.attributes[k].array.length; }
    out.setAttribute(k, new THREE.BufferAttribute(arr, first.itemSize));
  }
  return out;
}

// a part as flat-coloured, non-indexed geometry (vertex colours, facets tinted), moved by mat if given
const tintCol = new THREE.Color();
function tinted(g, color, mat, facets) {
  g = g.index ? g.toNonIndexed() : g; if (mat) g.applyMatrix4(mat);
  g.deleteAttribute("uv"); if (facets) g.deleteAttribute("normal"); if (!g.attributes.normal) g.computeVertexNormals();
  const n = g.attributes.position.count, c = new Float32Array(n * 3);
  tintCol.setHex(color);
  for (let i = 0; i < n; i++) { c[i * 3] = tintCol.r; c[i * 3 + 1] = tintCol.g; c[i * 3 + 2] = tintCol.b; }
  if (facets) facetTint(g, c);
  g.setAttribute("color", new THREE.BufferAttribute(c, 3));
  return g;
}
/** One piece as a single geometry with vertex colours, as the critters draw it (MeshBasicMaterial({ vertexColors: true })). */
export function pieceGeometry(p, w, h, opts) {
  const parts = pieceGeometries(p, w, h, opts).parts.map((q) => tinted(q.g, q.color, null, q.facets)), g = merge(parts);
  parts.forEach((q) => q.dispose());
  return g;
}

// ---------------------------------------------------------------- one piece's geometry
// A stack piece (or a hat) as geometry, in its own frame: base at y = 0, centred on x = z = 0, metres; w and h
// default to the piece's px size. Returns { parts: [{ g, color, facets }], profile } (profile: the turned outline,
// for the face wrap and the arms, or null). buildRig places these on the bones; the shape builder
// (shape-builder.html) uses them as primitives. face: this piece carries the face.
export function pieceGeometries(p, w = p.w * K, h = p.h * K, { face = false } = {}) {
  const parts = [], add = (g, color, mat, facets = false) => { if (mat) g.applyMatrix4(mat); parts.push({ g, color, facets }); };
  const M = (x, y, z, sx = 1, sy = 1, sz = 1) => new THREE.Matrix4().compose(new THREE.Vector3(x, y, z), new THREE.Quaternion(), new THREE.Vector3(sx, sy, sz));
  const segs = TUNE.sides, R0 = TUNE.round * K, zs = TUNE.depth;
  if (p.type === "thistle") { thistle(); return { parts, profile: null }; }
  // a shape from the shape builder (sf.js SHAPES): its parts, each a piece of its own shape, sized and placed in this w x h
  if (SHAPES[p.type]) {
    const S = SHAPES[p.type];
    for (const q of S.parts) {
      const sw = q.w * w, sh = q.h * h, rot = new THREE.Quaternion().setFromEuler(new THREE.Euler(...(q.rot || [0, 0, 0]).map((d) => d * Math.PI / 180)));
      const m = new THREE.Matrix4().compose(new THREE.Vector3(q.x * w, q.y * h, q.z * w * zs), rot, new THREE.Vector3(1, 1, q.sz)).multiply(new THREE.Matrix4().makeTranslation(0, -sh / 2, 0));
      for (const g of pieceGeometries({ type: q.type, color: q.c ?? p.color }, sw, sh).parts) add(g.g, g.color, m, g.facets);
    }
    return { parts, profile: null };
  }
  if (isTurned(p.type)) {
    const P = profile(p.type, w, h, Math.min(R0, h * 0.48, w * 0.3)).map((v) => new THREE.Vector2(Math.max(0, v.x), v.y));
    const n = p.type === "hex" ? 6 : segs;
    const g = new THREE.LatheGeometry(P, n, Math.PI / n);
    add(g, p.color, M(0, 0, 0, 1, 1, zs));
    return { parts, profile: P };
  }
  // crescents and clouds are thinner, with a small bevel, so the hollow and the puffs stay open
  const flat = p.type === "crescent" || p.type === "cloud", D = w * (flat ? 0.4 : 0.62) * zs, bev = Math.min(R0, h * (flat ? 0.08 : 0.3), w * 0.2, D * 0.35), s = new THREE.Shape(), ww = w - 2 * bev, hh = h - 2 * bev, rr = Math.min(R0 * 0.6, hh * 0.45, ww * 0.3);
  if (p.type === "rect") {
    const x0 = -ww / 2, y0 = bev; s.moveTo(x0 + rr, y0); s.lineTo(x0 + ww - rr, y0); s.quadraticCurveTo(x0 + ww, y0, x0 + ww, y0 + rr); s.lineTo(x0 + ww, y0 + hh - rr); s.quadraticCurveTo(x0 + ww, y0 + hh, x0 + ww - rr, y0 + hh);
    s.lineTo(x0 + rr, y0 + hh); s.quadraticCurveTo(x0, y0 + hh, x0, y0 + hh - rr); s.lineTo(x0, y0 + rr); s.quadraticCurveTo(x0, y0, x0 + rr, y0);
  } else if (p.type === "star") {
    const cx = 0, cy = h / 2, ro = Math.min(ww, hh) / 2 * 1.08, ri = ro * 0.5, pts = [];
    for (let k = 0; k < 10; k++) { const an = Math.PI / 2 + k * Math.PI / 5, r = k % 2 ? ri : ro; pts.push({ x: cx + Math.cos(an) * r * (ww / hh > 1 ? Math.min(ww / hh, 1.25) : 1), y: cy + Math.sin(an) * r }); }
    const rp = [], n = pts.length, rc = Math.min(rr * 1.2, ro * 0.22);
    for (let k = 0; k < n; k++) {
      const p0 = pts[(k - 1 + n) % n], q = pts[k], p1 = pts[(k + 1) % n], d0 = Math.hypot(p0.x - q.x, p0.y - q.y), d1 = Math.hypot(p1.x - q.x, p1.y - q.y), c = Math.min(rc, d0 * 0.4, d1 * 0.4);
      const ax2 = q.x + (p0.x - q.x) / d0 * c, ay2 = q.y + (p0.y - q.y) / d0 * c, bx = q.x + (p1.x - q.x) / d1 * c, by = q.y + (p1.y - q.y) / d1 * c;
      for (let t = 0; t <= 3; t++) { const u = t / 3, v = 1 - u; rp.push({ x: v * v * ax2 + 2 * v * u * q.x + u * u * bx, y: v * v * ay2 + 2 * v * u * q.y + u * u * by }); }
    }
    s.moveTo(rp[0].x, rp[0].y); for (let k = 1; k < rp.length; k++) s.lineTo(rp[k].x, rp[k].y); s.closePath();
  } else if (p.type === "crescent" || p.type === "cloud") {
    const pts = (p.type === "crescent" ? crescentPts : cloudPts)(ww, hh);
    s.moveTo(pts[0][0], bev + pts[0][1]); for (let k = 1; k < pts.length; k++) s.lineTo(pts[k][0], bev + pts[k][1]); s.closePath();
  } else {
    const r = hh / 6, x0 = -ww / 2, edge = ww / 2 - r;
    s.moveTo(x0 + rr, bev); s.lineTo(edge, bev);
    for (let k = 0; k < 3; k++) { const cy = bev + hh * (1 + 2 * k) / 6; s.absarc(edge, cy, r, -Math.PI / 2, Math.PI / 2, false); }
    s.lineTo(x0 + rr, bev + hh); s.quadraticCurveTo(x0, bev + hh, x0, bev + hh - rr); s.lineTo(x0, bev + rr); s.quadraticCurveTo(x0, bev, x0 + rr, bev);
  }
  const g = new THREE.ExtrudeGeometry(s, { depth: D - 2 * bev, bevelEnabled: bev > 0.001, bevelThickness: bev, bevelSize: bev, bevelSegments: 2, curveSegments: Math.max(3, segs >> 1) });
  g.translate(0, 0, -(D - 2 * bev) / 2);
  add(g, p.color);
  return { parts, profile: null };
// thistle head (Al, 2026-12-10): a round bloom filling its box, with a burst of pale dashes radiating all round its
// outline, standing just off it; no collar, no stem, no disc: the face sits right on the bloom
function thistle() {
  const r = thistleR(w, h), yc = h / 2, at = (x, y, z) => new THREE.Vector3(x, yc + y, z * zs), up = new THREE.Vector3(0, 1, 0);
  add(new THREE.SphereGeometry(r, 28, 18), p.color, M(0, yc, 0, 1, 1, zs));
  // the dashes: rings in a band around the front-facing plane, so from the front they radiate past the edge (none
  // over the face), and round the back half, hidden behind the bloom from the front, so turned it still has its burst
  const len = r * 0.32, gap = r * 1.12;
  for (const [zr, n, off] of [[0, 26, 0], [0.32, 22, 0.5], [-0.32, 22, 0.5], [-0.64, 17, 0], [-0.88, 9, 0.5]]) {
    const rr = Math.sqrt(1 - zr * zr);
    for (let i = 0; i < n; i++) {
      const a = (i + off) / n * Math.PI * 2, d = new THREE.Vector3(Math.cos(a) * rr, Math.sin(a) * rr, zr);
      const c = d.clone().multiplyScalar(gap + len / 2);
      add(new THREE.CylinderGeometry(r * 0.03, r * 0.03, len, 5), THISTLE.spike, new THREE.Matrix4().compose(at(c.x, c.y, c.z), new THREE.Quaternion().setFromUnitVectors(up, d), new THREE.Vector3(1, 1, 1)));
    }
  }
}
}

// ---------------------------------------------------------------- the rig (the builder's buildRig, display only)
const BONES = ["Hips", "Spine", "Spine1", "Spine2", "Neck", "Head", "HeadTop_End",
  "LeftShoulder", "LeftArm", "LeftForeArm", "LeftHand", "RightShoulder", "RightArm", "RightForeArm", "RightHand",
  "LeftUpLeg", "LeftLeg", "LeftFoot", "LeftToeBase", "RightUpLeg", "RightLeg", "RightFoot", "RightToeBase"];
const PARENT = { Spine: "Hips", Spine1: "Spine", Spine2: "Spine1", Neck: "Spine2", Head: "Neck", HeadTop_End: "Head",
  LeftShoulder: "Spine2", LeftArm: "LeftShoulder", LeftForeArm: "LeftArm", LeftHand: "LeftForeArm",
  RightShoulder: "Spine2", RightArm: "RightShoulder", RightForeArm: "RightArm", RightHand: "RightForeArm",
  LeftUpLeg: "Hips", LeftLeg: "LeftUpLeg", LeftFoot: "LeftLeg", LeftToeBase: "LeftFoot",
  RightUpLeg: "Hips", RightLeg: "RightUpLeg", RightFoot: "RightLeg", RightToeBase: "RightFoot" };
const BI = Object.fromEntries(BONES.map((n, i) => [n, i]));
const PART_BONES = ["Spine", "Spine1", "Spine2"];

// where a stack layer (rig.L[i] or rig.topL) sits in the rig's bind pose: its turn and tilt about its middle, lifted to its base
const rotOf = (l) => new THREE.Quaternion().setFromEuler(new THREE.Euler(0, (l.p.rotY || 0) * Math.PI / 180, (l.p.tilt || 0) * Math.PI / 180, "YXZ"));
/** The matrix that puts a layer's piece geometry (pieceGeometries, in its own frame) where buildRig draws it, in the rig's root space. */
export const placeOf = (l) => new THREE.Matrix4().makeTranslation(0, l.base + l.h / 2, 0).multiply(new THREE.Matrix4().makeRotationFromQuaternion(rotOf(l))).multiply(new THREE.Matrix4().makeTranslation(0, -l.h / 2, 0));
/** The bone a piece rides on: parts[i] -> Spine, Spine1, Spine2 (Spine2 from the fourth up), "top" (the hat) -> Head. */
export const boneOf = (key) => (key === "top" ? "Head" : PART_BONES[+key] || "Spine2");

export function buildRig(gene, faceStr = gene.face) {
  const lw = TUNE.limb, footR = (3 + lw * 0.45) * 0.5 * K, ankle = footR;
  // join points from the shape builder (critter.js joinOf): where the legs hang, the shoulder, where the next part sits
  const lj = legJoin(gene), l1 = gene.legLen / 2 * K, hip0 = ankle + gene.legLen * K, hipHalf = lj.hipHalf * K;
  const L = []; let y = hip0 - lj.drop * K;
  for (const p of gene.parts) { y += gapOf(p) * K; const h = p.h * K, w = p.w * K; L.push({ base: y, top: y + h, h, w, p }); y += nextAt(p) * K; }
  const bodyTop = y + K;
  // gene.headY (px, optional, as the builder's Head height): nudges the hat down into the stack or up off it
  const hy = headYOf(gene) * K;
  let topL = null; if (gene.topper) { const t = gene.topper; topL = { base: bodyTop - K + hy, top: bodyTop - K + hy + t.h * K, h: t.h * K, w: t.w * K, p: t }; }
  const headTop = topL ? topL.top : bodyTop + 0.02;
  const R = {};
  R.Hips = [0, hip0, 0]; R.Spine = [0, L[0].base, 0]; R.Spine1 = [0, L[1] ? L[1].base : L[0].base + L[0].h * 0.5, 0];
  R.Spine2 = [0, L[2] ? L[2].base : R.Spine1[1] + (L[1] ? L[1].h * 0.5 : L[0].h * 0.25), 0];
  R.Neck = [0, bodyTop, 0]; R.Head = [0, bodyTop, 0]; R.HeadTop_End = [0, headTop, 0];
  const a = L[gene.armPart], aj = joinOf(a.p, "arms"), ay = a.base + (aj ? aj.y * K : a.h * (ARM_AT[a.p.type] ?? 0.45));
  let ax;
  if (aj) ax = Math.max(Math.abs(aj.x) * K, 0.02);
  else if (a.p.type === "thistle") ax = thistleR(a.w, a.h) * 0.92;
  else if (SHAPES[a.p.type]) { const t = (ay - a.base) / a.h, on = SHAPES[a.p.type].parts.filter((q) => Math.abs(t - q.y) <= q.h / 2);
    ax = Math.max(0.04, ...on.map((q) => (Math.abs(q.x) + q.w / 2) * a.w * 0.92 - 2 * K)); }
  else if (isTurned(a.p.type)) { const P = profile(a.p.type, a.w, a.h, TUNE.round * K); ax = Math.max(radiusAt(P, ay - a.base) * 0.92, 0.04); } else ax = a.w / 2 - 2 * K;
  const al = gene.armLen / 2 * K;
  for (const s of [1, -1]) {
    const S = s > 0 ? "Left" : "Right";
    R[S + "Shoulder"] = [s * ax * 0.5, ay, 0]; R[S + "Arm"] = [s * ax, ay, 0]; R[S + "ForeArm"] = [s * (ax + al), ay, 0]; R[S + "Hand"] = [s * (ax + 2 * al), ay, 0];
    R[S + "UpLeg"] = [s * hipHalf, hip0, 0]; R[S + "Leg"] = [s * hipHalf, hip0 - l1, 0]; R[S + "Foot"] = [s * hipHalf, ankle, 0]; R[S + "ToeBase"] = [s * hipHalf, ankle * 0.5, (1.5 + lw * 0.3) * K + footR * 1.2];
  }
  const bones = BONES.map((n) => { const b = new THREE.Bone(); b.name = n; return b; });
  bones.forEach((b, i) => {
    const n = BONES[i], p = R[n], par = PARENT[n];
    if (par) { const q = R[par]; b.position.set(p[0] - q[0], p[1] - q[1], p[2] - q[2]); bones[BI[par]].add(b); } else b.position.set(...p);
  });
  const root = new THREE.Group(); root.add(bones[0]); root.updateMatrixWorld(true);
  const skeleton = new THREE.Skeleton(bones);

  const geos = [];
  const push = (g, boneName, color, mat, facets) => {
    g = tinted(g, color, mat, facets);
    const n = g.attributes.position.count, si = new Uint16Array(n * 4), sw = new Float32Array(n * 4);
    for (let i = 0; i < n; i++) { si[i * 4] = BI[boneName]; sw[i * 4] = 1; }
    g.setAttribute("skinIndex", new THREE.Uint16BufferAttribute(si, 4)); g.setAttribute("skinWeight", new THREE.Float32BufferAttribute(sw, 4));
    geos.push(g);
  };
  const M = (x, y, z, sx = 1, sy = 1, sz = 1) => new THREE.Matrix4().compose(new THREE.Vector3(x, y, z), new THREE.Quaternion(), new THREE.Vector3(sx, sy, sz));
  const segs = TUNE.sides, R0 = TUNE.round * K, zs = TUNE.depth;
  const place = placeOf;
  function piece(l, boneName) {
    const r = pieceGeometries(l.p, l.w, l.h, { face: l === L[gene.faceIdx] });
    for (const q of r.parts) push(q.g, boneName, q.color, place(l), q.facets);
    return r.profile;
  }
  const profiles = L.map((l, i) => piece(l, boneOf(i)));
  if (topL) piece(topL, "Head");

  const limbCol = limbOf(gene), limbR = lw * 0.5 * K, armR = lw * 0.75 * 0.5 * K;
  const tube = (a2, b, r, bone) => {
    const A = new THREE.Vector3(...a2), Bv = new THREE.Vector3(...b), len = A.distanceTo(Bv);
    const g = new THREE.CylinderGeometry(r, r, len, Math.max(5, segs >> 1), 1, true); const q = new THREE.Quaternion().setFromUnitVectors(new THREE.Vector3(0, 1, 0), Bv.clone().sub(A).normalize());
    push(g, bone, limbCol, new THREE.Matrix4().compose(A.clone().add(Bv).multiplyScalar(0.5), q, new THREE.Vector3(1, 1, 1)));
  };
  const ball = (c, r, bone, sx = 1, sy = 1, sz = 1) => push(new THREE.SphereGeometry(r, Math.max(6, segs >> 1) + 2, Math.max(4, segs >> 2) + 2), bone, limbCol, M(c[0], c[1], c[2], sx, sy, sz));
  for (const s of [1, -1]) {
    const S = s > 0 ? "Left" : "Right";
    tube(R[S + "UpLeg"], R[S + "Leg"], limbR, S + "UpLeg"); ball(R[S + "Leg"], limbR, S + "Leg"); tube(R[S + "Leg"], R[S + "Foot"], limbR, S + "Leg");
    const ft = R[S + "Foot"]; ball([ft[0], ft[1], ft[2] + (1.5 + lw * 0.3) * K], 1, S + "Foot", (3 + lw * 0.45) * 0.6 * K, footR, (6 + lw * 0.9) * 0.5 * K);
    if (gene.arms !== false) {
      ball(R[S + "Arm"], armR, S + "Arm"); tube(R[S + "Arm"], R[S + "ForeArm"], armR, S + "Arm"); ball(R[S + "ForeArm"], armR, S + "ForeArm"); tube(R[S + "ForeArm"], R[S + "Hand"], armR, S + "ForeArm");
      ball(R[S + "Hand"], Math.max(2.2, lw * 0.75 * 0.9) * K, S + "Hand");
    }
  }
  const geom = merge(geos);
  geos.forEach((g) => g.dispose());
  // shadeless, like the builder and the 2D critters: flat fills
  const body = new THREE.SkinnedMesh(geom, new THREE.MeshBasicMaterial({ vertexColors: true, skinning: true }));
  body.frustumCulled = false; root.add(body); body.bind(skeleton);

  const fl = L[gene.faceIdx], fp = fl.p, tR = fp.type === "thistle" ? thistleR(fl.w, fl.h) : 0;
  let faceCol = isDark(fp.color) ? "#ffffff" : "#0d0d0d";
  // a builder shape's face sits on its face part: in front of that part, across it
  const fs = SHAPES[fp.type] && SHAPES[fp.type].parts[SHAPES[fp.type].face], fx = fs ? fs.x * fl.w : 0;
  const fz = fs ? fs.z * fl.w * zs + fs.w * fl.w * (isTurned(fs.type) ? 0.5 : 0.31) * zs * fs.sz + 0.004 : 0;
  const Wf = (tR ? tR * 1.68 : fs ? Math.min(fs.w * fl.w * 0.84, fs.h * fl.h * 1.5) : Math.min(fl.w * 0.84, fl.h * 1.5)) * faceScaleOf(gene), Hf = Wf / 2, dyFace = { dome: -0.18, bowl: 0.15, kite: -0.06, trap: 0.12, acorn: -0.12 }[fp.type] || 0;
  const cy = (tR ? fl.base + fl.h / 2 : fs ? fl.base + fl.h * fs.y : fl.base + fl.h * (0.5 + dyFace)) + faceYOf(gene) * K; // gene.faceY nudges it up or down
  const nx = 12, ny = 6, pos = [], uv = [], idx = [];
  const P = profiles[gene.faceIdx];
  for (let j = 0; j <= ny; j++) for (let i = 0; i <= nx; i++) {
    const u = i / nx, v = j / ny, yy = cy + (v - 0.5) * Hf;
    let X, Z;
    if (P) {
      const r = Math.max(radiusAt(P, clamp(yy - fl.base, 0, fl.h)), 0.01) * 1.012 + 0.002, ang = (u - 0.5) * Wf / Math.max(r, 1e-3);
      const an = clamp(ang, -1.35, 1.35); X = Math.sin(an) * r; Z = Math.cos(an) * r * zs;
    } else { X = fx + (u - 0.5) * Wf; Z = tR ? tR * zs + 0.004 : fs ? fz : fl.w * 0.62 * zs / 2 + 0.003; }
    const fv = new THREE.Vector3(X, yy - (fl.base + fl.h / 2), Z).applyQuaternion(rotOf(fl));
    pos.push(fv.x, fv.y + fl.base + fl.h / 2, fv.z); uv.push(u, v);
  }
  for (let j = 0; j < ny; j++) for (let i = 0; i < nx; i++) { const a2 = j * (nx + 1) + i, b = a2 + 1, c = a2 + nx + 1, d = c + 1; idx.push(a2, b, d, a2, d, c); }
  const fg = new THREE.BufferGeometry(); fg.setAttribute("position", new THREE.Float32BufferAttribute(pos, 3)); fg.setAttribute("uv", new THREE.Float32BufferAttribute(uv, 2)); fg.setIndex(idx); fg.computeVertexNormals();
  const fn = fg.attributes.position.count, fsi = new Uint16Array(fn * 4), fsw = new Float32Array(fn * 4);
  for (let i = 0; i < fn; i++) { fsi[i * 4] = BI[PART_BONES[gene.faceIdx] || "Spine2"]; fsw[i * 4] = 1; }
  fg.setAttribute("skinIndex", new THREE.Uint16BufferAttribute(fsi, 4)); fg.setAttribute("skinWeight", new THREE.Float32BufferAttribute(fsw, 4));
  const tex = new THREE.CanvasTexture(faceCanvas(faceStr, faceCol)); tex.anisotropy = 4;
  const faces = new Map([[faceStr, tex]]);
  const faceMat = new THREE.MeshBasicMaterial({ map: tex, transparent: true, alphaTest: 0.35, skinning: true, polygonOffset: true, polygonOffsetFactor: -2, polygonOffsetUnits: -2, depthWrite: false });
  const face = new THREE.SkinnedMesh(fg, faceMat); face.frustumCulled = false; face.renderOrder = 2; root.add(face); face.bind(skeleton);
  root.updateMatrixWorld(true);
  const B = Object.fromEntries(bones.map((b) => [b.name, b]));
  // swap the face decal (blinks): each face string is drawn once
  const setFace = (str) => {
    if (!faces.has(str)) { const t = new THREE.CanvasTexture(faceCanvas(str, faceCol, halo)); t.anisotropy = 4; faces.set(str, t); }
    const t = faces.get(str); if (faceMat.map !== t) { faceMat.map = t; faceMat.needsUpdate = true; }
  };
  // the face halo (faceCanvas): off by default; setFaceHalo(colour) draws every face this rig has with it, null takes it off
  let halo = null;
  const setFaceHalo = (c = null) => {
    halo = c == null ? null : typeof c === "number" ? "#" + c.toString(16).padStart(6, "0") : String(c);
    faces.forEach((t, str) => { t.image = faceCanvas(str, faceCol, halo); t.needsUpdate = true; });
  };
  // the face's ink: by default light on a dark piece, dark on a light one; setFaceInk(colour) overrides it (a fill that hides
  // the piece's own colour, such as the gradient, picks the ink for itself), null goes back to the default
  const ink0 = faceCol;
  const setFaceInk = (c = null) => {
    faceCol = c == null ? ink0 : typeof c === "number" ? "#" + c.toString(16).padStart(6, "0") : String(c);
    faces.forEach((t, str) => { t.image = faceCanvas(str, faceCol, halo); t.needsUpdate = true; });
  };
  let fill = null;
  const dispose = () => { if (fill) fill.dispose(); geom.dispose(); body.material.dispose(); fg.dispose(); faces.forEach((t) => t.dispose()); faceMat.dispose(); };
  const rig = { root, B, L, topL, headTop, hipHalf, hip0, l1, faceIdx: gene.faceIdx, setFace, setFaceHalo, setFaceInk, dispose };
  // gene.fill (optional): a fill over every piece, such as { type: "gradient" } (pattern3d.js addFill), seeded by the gene
  if (gene.fill) fill = addFill(rig, gene.fill, gene.seed);
  return rig;
}

// ---------------------------------------------------------------- poses: the 2D sticker's three arm poses, on the bones
// Same angles as critter.js layout(): the upper arm leaves the shoulder at `ang`, the forearm bends by `bend`.
const ARMS = { rest: [-0.75, 0.35], up: [0.85, 0.25], down: [-1.25, 0.15] };
function pose(rig, gene, which, swing = 0) {
  const [ang0, bend] = ARMS[which] || ARMS.rest, el = bend * (ang0 > 0 ? 1 : -1), ang = ang0 + swing;
  if (gene.arms !== false) for (const s of [1, -1]) {
    const S = s > 0 ? "Left" : "Right";
    // rest direction is +X (left) / -X (right); a turn about Z lifts or drops it, a little forward so it reads in 3D
    rig.B[S + "Arm"].quaternion.setFromEuler(new THREE.Euler(0, -s * 0.35, s * ang, "YXZ"));
    rig.B[S + "ForeArm"].quaternion.setFromEuler(new THREE.Euler(0, 0, s * el));
  }
  rig.root.updateMatrixWorld(true);
}

// ---------------------------------------------------------------- motion: critter.js motion() on the bones
// motion() is in critter units (2D px, y up, degrees counter-clockwise), the same numbers the 2D sticker
// and Flutter use; here each one lands on the bone it belongs to:
//   hop / shift / root  the whole critter (root group): jump, side shake, rock about the feet
//   lift                the hips rise; the legs stretch so the feet stay planted
//   sx / sy             squash and stretch of the stack from the hips (Spine)
//   sway[i]             each layer's lean on its own bone (Spine, Spine1, Spine2): a lagged wave up the stack
//   topper              the hat's follow-through (Head); arm: the arms swing up from the mood's pose
//   blink               the face decal swaps to closed eyes
const D2R = Math.PI / 180;
function applyMotion(rig, gene, m, which, face) {
  const B = rig.B;
  rig.root.position.set(m.shift * K, m.hop * K, 0);
  rig.root.rotation.set(0, 0, m.root * D2R);
  const lift = m.lift * K;
  B.Hips.position.y = rig.hip0 + lift;
  const s = (2 * rig.l1 + lift) / (2 * rig.l1);
  for (const S of ["Left", "Right"]) { B[S + "UpLeg"].scale.set(1, s, 1); B[S + "Foot"].scale.set(1, 1 / s, 1); }
  B.Spine.scale.set(m.sx, m.sy, m.sx);
  ["Spine", "Spine1", "Spine2"].forEach((n, i) => B[n].rotation.set(0, 0, (m.sway[i] || 0) * D2R));
  B.Head.rotation.set(0, 0, gene.topper ? m.topper * D2R : 0);
  pose(rig, gene, which, m.arm * D2R);
  rig.setFace(m.blink ? blinkFace(face) : face);
}
// back to the rest pose (after a clip was sampled)
function resetRig(rig) {
  for (const b of Object.values(rig.B)) { b.quaternion.identity(); b.scale.set(1, 1, 1); }
  rig.B.Hips.position.y = rig.hip0; rig.B.Hips.position.x = rig.B.Hips.position.z = 0; rig.root.position.set(0, 0, 0); rig.root.rotation.set(0, 0, 0);
}

// ---------------------------------------------------------------- moves: mocap clips a state can play instead
// web/moves/vinish.json holds vinish.dev's 36 clips (CC BY 4.0), retargeted onto this rig by Sticker studio's Add moves
// import: per bone, local quaternions from the rest pose, and the hips' offset in hip heights. tokens.json "stateMoves"
// says, per app (the critter's name), which clip a state plays (sf.js STATE_MOVES: app -> {state: clip}); an app or a
// state with none keeps its procedural motion above. setStateMove() changes it on this page (the design page's picker)
// and the live critters with that name, in that state, follow.
// <sf-critter3d move="Run"> plays a clip whatever its state; move="none" keeps the procedural motion.
let MOVES = null;
export const loadMoves = () => MOVES || (MOVES = fetch(new URL("./moves/vinish.json", import.meta.url)).then((r) => { if (!r.ok) throw new Error("moves " + r.status); return r.json(); }));
const stateMoves = JSON.parse(JSON.stringify(STATE_MOVES));
export const getStateMoves = (app) => ({ ...(stateMoves[app] || {}) });
export function setStateMove(app, state, clip) {
  const m = (stateMoves[app] ||= {});
  if (clip) m[state] = clip; else delete m[state];
  if (typeof document !== "undefined") document.querySelectorAll("sf-critter3d:not([still]):not([move])").forEach((e) => {
    if (e.getAttribute("name") === app && (e.getAttribute("mood") || "idle") === state) e.render(); });
}
const qa = new THREE.Quaternion(), qb = new THREE.Quaternion();
// clip time t (s), looping, onto the bones; in place (the hips only rise and fall), with the face's blink
function applyClip(rig, clip, t, face, blink) {
  const B = rig.B, f = (t * clip.fps) % (clip.n - 1), i = Math.floor(f), u = f - i;
  rig.root.position.set(0, 0, 0); rig.root.rotation.set(0, 0, 0); B.Spine.scale.set(1, 1, 1);
  for (const S of ["Left", "Right"]) { B[S + "UpLeg"].scale.set(1, 1, 1); B[S + "Foot"].scale.set(1, 1, 1); }
  for (const n in clip.q) { const b = B[n]; if (!b) continue; const a = clip.q[n]; qa.fromArray(a, i * 4); qb.fromArray(a, (i + 1) * 4); b.quaternion.copy(qa.slerp(qb, u)); }
  B.Hips.position.set(0, rig.hip0 * (1 + lerp(clip.h[i * 3 + 1], clip.h[i * 3 + 4], u)), 0);
  // a critter's body is rounder than a person's: lying down (plank, push-up, death) it would sink into the floor,
  // so lift it until the stack rests on the ground (standing, the stack is well above it and nothing moves)
  rig.root.updateMatrixWorld(true);
  const rad = Math.max(...rig.L.map((l) => l.w)) / 2 * 0.9;
  let lo = 0; for (const n of ["Spine1", "Spine2", "Neck", "HeadTop_End"]) lo = Math.min(lo, B[n].getWorldPosition(v3).y - rad);
  if (lo < 0) { rig.root.position.y = -lo; rig.root.updateMatrixWorld(true); }
  rig.setFace(blink ? blinkFace(face) : face);
}
const v3 = new THREE.Vector3();
// where the critter goes during a clip, so the camera can hold all of it
function clipPoints(rig, gene, clip, face) {
  const pts = [], dur = (clip.n - 1) / clip.fps;
  for (let k = 0; k < 24; k++) { applyClip(rig, clip, dur * k / 24, face, false); posePoints(rig, gene, pts); }
  return pts;
}
// where the critter is in the pose it holds now (the stack's layers as balls round their bones, and the hands and feet)
function posePoints(rig, gene, pts = []) {
  const maxW = Math.max(...gene.parts.map((p) => p.w)) * K / 2 + 0.02;
  rig.root.updateMatrixWorld(true);
  for (const n of ["Hips", "Spine", "Spine1", "Spine2", "Head", "HeadTop_End"]) { const w = rig.B[n].getWorldPosition(new THREE.Vector3());
    for (const o of [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]]) pts.push(w.clone().add(new THREE.Vector3(...o).multiplyScalar(maxW))); }
  for (const n of ["LeftHand", "RightHand", "LeftToeBase", "RightToeBase", "LeftFoot", "RightFoot"]) { const w = rig.B[n].getWorldPosition(new THREE.Vector3());
    for (const o of [-1, 1]) pts.push(w.clone().add(new THREE.Vector3(o * 0.04, o * 0.04, 0))); }
  return pts;
}

// ---------------------------------------------------------------- rendering
let R3 = null;
function stage() {
  if (R3) return R3;
  const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true, preserveDrawingBuffer: true });
  renderer.setClearColor(0x000000, 0);
  const scene = new THREE.Scene();
  const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0.01, 50);
  renderer.setPixelRatio(1);
  return (R3 = { renderer, scene, camera });
}
// Render obj into the bottom-left W x H of the shared canvas (resizing a WebGL canvas per critter per frame
// is slow, so it only grows); returns where the picture is, in 2D canvas coordinates.
function glRender(obj, cam, W, H) {
  const { renderer, scene } = stage(), cv = renderer.domElement;
  if (cv.width < W || cv.height < H) renderer.setSize(Math.max(W, cv.width), Math.max(H, cv.height), false);
  // clear it all first: drawImage samples a pixel past the edge, which would pick up the last critter drawn there
  renderer.setScissorTest(false); renderer.clear();
  renderer.setViewport(0, 0, W, H); renderer.setScissor(0, 0, W, H); renderer.setScissorTest(true);
  scene.add(obj); renderer.render(scene, cam); scene.remove(obj);
  return { src: cv, sx: 0, sy: cv.height - H, W, H };
}
// Fit an orthographic camera round the critter for a view; `room` adds space for motion
// (top, sides, bottom as fractions of the height). Returns the camera box.
function frameCam(cam, rig, gene, view, room = [0, 0, 0], extra = []) {
  const v = VIEWS[view], d = 6;
  cam.position.set(Math.sin(v.yaw) * Math.cos(v.pitch) * d, rig.headTop / 2 + Math.sin(v.pitch) * d, Math.cos(v.yaw) * Math.cos(v.pitch) * d);
  cam.lookAt(0, rig.headTop / 2, 0); cam.updateMatrixWorld(true);
  const pts = [];
  const maxW = Math.max(...gene.parts.map((p) => p.w), gene.topper ? gene.topper.w : 0) * K / 2 + 0.02;
  for (const x of [-maxW, maxW]) for (const y of [0, rig.headTop]) for (const z of [-maxW, maxW]) pts.push(new THREE.Vector3(x, y, z));
  for (const n of ["LeftHand", "RightHand", "LeftForeArm", "RightForeArm"]) {
    const w = rig.B[n].getWorldPosition(new THREE.Vector3());
    for (const o of [-1, 1]) pts.push(w.clone().add(new THREE.Vector3(o * 0.04, o * 0.04, 0)));
  }
  const inv = cam.matrixWorldInverse;
  let x0 = Infinity, x1 = -Infinity, y0 = Infinity, y1 = -Infinity;
  for (const p of pts) { const q = p.applyMatrix4(inv); x0 = Math.min(x0, q.x); x1 = Math.max(x1, q.x); y0 = Math.min(y0, q.y); y1 = Math.max(y1, q.y); }
  const pad = (y1 - y0) * 0.04; x0 -= pad; x1 += pad; y0 -= pad; y1 += pad;
  const h = y1 - y0, rest = { x0, x1, y0, y1 };
  x0 -= room[1] * h; x1 += room[1] * h; y1 += room[0] * h; y0 -= room[2] * h;
  // and anywhere a clip takes it (extra points), with the same margin
  // (nothing goes below the ground)
  for (const p of extra) { const q = p.clone().setY(Math.max(0, p.y)).applyMatrix4(inv); x0 = Math.min(x0, q.x - pad); x1 = Math.max(x1, q.x + pad); y0 = Math.min(y0, q.y - pad); y1 = Math.max(y1, q.y + pad); }
  Object.assign(cam, { left: x0, right: x1, top: y1, bottom: y0 }); cam.updateProjectionMatrix();
  return { x0, x1, y0, y1, rest };
}
// Views: "front" faces you; "three-quarter" (the default) turns a little and looks down a touch, so the depth shows.
const VIEWS = { front: { yaw: 0, pitch: 0.08 }, "three-quarter": { yaw: -0.42, pitch: 0.22 }, side: { yaw: -Math.PI / 2, pitch: 0.12 } };

const RIM = Math.round(CRITTER.outlineWidth * 1.6); // device px of the sticker rim at the render scale below
// a critter whose gene says outline: false (Thistledown's, tk-fe62) has no rim: just its own flat fills
const rimFor = (gene, rim) => (gene && gene.outline === false ? 0 : rim);
const cache = new Map();

/**
 * PNG data URL of a critter in 3D, cropped to the critter plus its rim.
 * opts: name | seed | gene, mood, face, view ("three-quarter" | "front" | "side"), px (render height, default 384),
 *   move (a clip in web/moves/vinish.json, such as "Run") and at (how far through it, 0 to 1, default 0.3): the critter
 *   holds that frame of the clip. The scale stays the standing critter's, so a sitting critter comes out shorter
 *   than px and a running one wider: `rest` is the standing height in the PNG's px, to size posed critters alike.
 */
export async function critterPNG(opts = {}) {
  const gene = opts.gene ? sanitizeGene(opts.gene) : opts.seed != null ? makeGene(+opts.seed) : mascotGene(opts.name ?? "stagfoo");
  const mood = opts.mood || "idle", view = VIEWS[opts.view] ? opts.view : "three-quarter", px = opts.px || 384;
  const face = faceFor(gene, { mood, face: opts.face, name: opts.name });
  const move = opts.move && opts.move !== "none" ? opts.move : null, at = opts.at ?? 0.3;
  const key = JSON.stringify([gene, face, poseFor(mood), view, px, move, move && at]);
  if (cache.has(key)) return cache.get(key);
  const job = (async () => {
    if (document.fonts) await document.fonts.ready.catch(() => {});
    const clip = move ? (await loadMoves()).clips[move] : null;
    if (move && !clip) throw new Error(`critterPNG: no move "${move}"`);
    const { camera } = stage();
    const rig = buildRig(gene, face);
    pose(rig, gene, poseFor(mood));
    let box = frameCam(camera, rig, gene, view);
    const scale = px / (box.y1 - box.y0); // px per world unit, from the standing critter
    if (clip) {
      resetRig(rig); applyClip(rig, clip, at * (clip.n - 1) / clip.fps, face, false);
      // frame the pose it holds: where its bones are now (and nothing below the ground), at the standing scale
      const pts = posePoints(rig, gene).map((p) => p.setY(Math.max(0, p.y)));
      box = frameCam(camera, rig, gene, view, [0, 0, 0], pts);
    }
    const H = Math.max(8, Math.round(scale * (box.y1 - box.y0))), W = Math.max(8, Math.round(scale * (box.x1 - box.x0)));
    const shot = glRender(rig.root, camera, W, H);
    rig.dispose();
    return { ...rimmed(shot, rimFor(gene, RIM)), rest: px };
  })();
  cache.set(key, job);
  return job;
}

// the sticker rim: the silhouette, grown by RIM px in the outline colour, under the render; then crop to it
// draw a shot with its rim into g (a 2D context of the shot's size plus `pad` all round), using sil as scratch
function drawRimmed(g, sil, { src, sx, sy, W, H }, rim, pad, n = 16) {
  // no rim: the render alone (a silhouette under it, even unspread, would darken its soft edges)
  if (rim <= 0) { g.clearRect(0, 0, g.canvas.width, g.canvas.height); g.drawImage(src, sx, sy, W, H, pad, pad, W, H); return; }
  const s = sil.getContext("2d");
  s.globalCompositeOperation = "source-over"; s.clearRect(0, 0, sil.width, sil.height);
  for (let a = 0; a < n; a++) { const t = a / n * Math.PI * 2; s.drawImage(src, sx, sy, W, H, pad + Math.cos(t) * rim, pad + Math.sin(t) * rim, W, H); }
  s.globalCompositeOperation = "source-in"; s.fillStyle = CRITTER.outline; s.fillRect(0, 0, sil.width, sil.height);
  g.clearRect(0, 0, g.canvas.width, g.canvas.height);
  g.drawImage(sil, 0, 0); g.drawImage(src, sx, sy, W, H, pad, pad, W, H);
}
function rimmed(shot, rim = RIM) {
  const { W, H } = shot, pad = rim + 2, cv = document.createElement("canvas"); cv.width = W + pad * 2; cv.height = H + pad * 2;
  const g = cv.getContext("2d"), sil = document.createElement("canvas"); sil.width = cv.width; sil.height = cv.height;
  drawRimmed(g, sil, shot, rim, pad);
  // crop to what was drawn
  const { data } = g.getImageData(0, 0, cv.width, cv.height);
  let cx0 = cv.width, cx1 = 0, cy0 = cv.height, cy1 = 0;
  for (let y = 0; y < cv.height; y++) for (let x = 0; x < cv.width; x++) if (data[(y * cv.width + x) * 4 + 3] > 8) {
    if (x < cx0) cx0 = x; if (x > cx1) cx1 = x; if (y < cy0) cy0 = y; if (y > cy1) cy1 = y;
  }
  if (cx1 < cx0) return { url: cv.toDataURL("image/png"), w: cv.width, h: cv.height };
  const out = document.createElement("canvas"); out.width = cx1 - cx0 + 1; out.height = cy1 - cy0 + 1;
  out.getContext("2d").drawImage(cv, -cx0, -cy0);
  return { url: out.toDataURL("image/png"), w: out.width, h: out.height };
}

/** base64url of a gene, for #gene= links (the 3D builder and Sticker studio read it). */
export const geneB64 = (g) => btoa(String.fromCharCode(...new TextEncoder().encode(JSON.stringify(g)))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

// ---------------------------------------------------------------- live critters
// Each moving critter keeps its rig and a 2D canvas; one ticker poses and renders the ones on screen,
// through the shared WebGL context, at up to 30 fps. The camera box has room for the hop and the rock,
// and the canvas hangs over the element's edges by that much, so the critter at rest fills the same
// box a still one does and the layout doesn't move.
const ROOM = [0.16, 0.1, 0.02]; // top, sides, bottom, as fractions of the critter's height
const live = new Set();
let raf = 0, last = 0;
const reduce = typeof matchMedia === "function" ? matchMedia("(prefers-reduced-motion: reduce)") : null;
const io = typeof IntersectionObserver === "function"
  ? new IntersectionObserver((es) => { for (const e of es) { const c = e.target._live; if (!c) continue; c.visible = e.isIntersecting; if (c.visible) c.t0 = 0; } kick(); }, { rootMargin: "64px" }) : null;
function kick() { if (!raf && live.size && !(reduce && reduce.matches)) raf = requestAnimationFrame(tick); }
function tick(now) {
  raf = 0;
  if (now - last >= 32) { last = now; for (const c of live) if (c.visible) c.draw(now); }
  if (live.size && !(reduce && reduce.matches)) raf = requestAnimationFrame(tick);
}
reduce && reduce.addEventListener?.("change", () => { for (const c of live) c.draw(0, 0); kick(); });

class LiveCritter {
  constructor(gene, mood, face, view, size, clip, say) {
    this.gene = gene; this.mood = mood; this.face = face; this.say = say || ""; this.which = poseFor(mood); this.L2 = layout(gene, this.which); this.clip = clip || null;
    this.rig = buildRig(gene, face);
    this.cam = new THREE.OrthographicCamera(-1, 1, 1, -1, 0.01, 50);
    const extra = this.clip ? clipPoints(this.rig, gene, this.clip, face) : [];
    resetRig(this.rig); pose(this.rig, gene, this.which);
    const box = frameCam(this.cam, this.rig, gene, view, ROOM, extra), r = box.rest;
    const dpr = Math.min(devicePixelRatio || 1, 2), unit = size / (r.y1 - r.y0); // css px per camera unit
    this.H = Math.ceil((box.y1 - box.y0) * unit * dpr); this.W = Math.max(8, Math.round(this.H * (box.x1 - box.x0) / (box.y1 - box.y0)));
    this.rim = rimFor(gene, Math.max(2, Math.round(1.6 * dpr))); this.pad = this.rim + 2;
    this.canvas = document.createElement("canvas"); this.canvas.className = "sf-critter3d-live";
    this.canvas.width = this.W + this.pad * 2; this.canvas.height = this.H + this.pad * 2;
    const k = 1 / dpr;
    Object.assign(this.canvas.style, { width: this.canvas.width * k + "px", height: this.canvas.height * k + "px",
      left: -((r.x0 - box.x0) * unit + this.pad * k) + "px", top: -((box.y1 - r.y1) * unit + this.pad * k) + "px" });
    this.box = { w: Math.round((r.x1 - r.x0) * unit), h: size };
    this.sil = document.createElement("canvas"); this.sil.width = this.canvas.width; this.sil.height = this.canvas.height;
    this.g = this.canvas.getContext("2d");
    this.t0 = 0; this.visible = !io;
  }
  draw(now, t) {
    if (t == null) { if (!this.t0) this.t0 = now; t = (now - this.t0) / 1000; }
    const m = motion(this.gene, this.mood, t, this.L2);
    // talking: with a say, the mouth follows its letters (critter.js talkAt), then rests a beat, and again
    const face = this.say ? talkAt(this.face, this.say, t) : this.face;
    if (this.clip) applyClip(this.rig, this.clip, t, face, m.blink); else applyMotion(this.rig, this.gene, m, this.which, face);
    this.rig.root.updateMatrixWorld(true);
    drawRimmed(this.g, this.sil, glRender(this.rig.root, this.cam, this.W, this.H), this.rim, this.pad, 12);
  }
  start(el) { el._live = this; live.add(this); io ? io.observe(el) : 0; this.el = el; this.draw(0, 0); kick(); }
  stop() { live.delete(this); if (this.el) { io && io.unobserve(this.el); this.el._live = null; } this.rig.dispose(); }
}

// ---------------------------------------------------------------- <sf-critter3d>
// Attributes as <sf-critter>: name | seed | gene (JSON), mood, face, size (px tall), say, view, still (a PNG, no motion),
// fill (a fill over every piece: "gradient", pattern3d.js; "none" takes a gene's own fill off).
// With `link`, it opens in the 3D builder (stack-critters-3d, next to this page) with its gene.
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
if (typeof customElements !== "undefined" && !customElements.get("sf-critter3d")) {
  customElements.define("sf-critter3d", class extends HTMLElement {
    static observedAttributes = ["gene", "name", "seed", "mood", "face", "size", "say", "view", "still", "link", "move", "fill"];
    connectedCallback() { this.render(); }
    attributeChangedCallback() { if (this.isConnected) this.render(); }
    async render() {
      const a = (k) => this.getAttribute(k), n = (this._n = (this._n || 0) + 1);
      let gene; try { gene = a("gene") ? JSON.parse(a("gene")) : undefined; } catch { gene = undefined; }
      const size = +(a("size") || 120), mood = a("mood") || "idle";
      const opts = { name: a("name") ?? undefined, seed: a("seed") ?? undefined, gene, mood, face: a("face") || undefined, view: a("view") || undefined,
        px: Math.min(768, Math.ceil(size * Math.min(devicePixelRatio || 1, 2) * 1.5)) };
      this.classList.toggle("sf-still", this.hasAttribute("still"));
      if (!this.firstChild) this.innerHTML = `<span class="sf-critter3d-wait" style="height:${size}px"></span>`;
      let resolved = gene ? sanitizeGene(gene) : opts.seed != null ? makeGene(+opts.seed) : mascotGene(opts.name ?? "stagfoo");
      // fill="gradient": a fill over every piece (gene.fill, pattern3d.js), on top of whatever gene this is
      if (a("fill")) { resolved = { ...resolved, fill: a("fill") === "none" ? undefined : { type: a("fill") } }; opts.gene = resolved; }
      const faceStr = faceFor(resolved, { mood, face: opts.face, name: opts.name });
      const label = a("say") || `critter ${faceStr}`;
      const href = this.hasAttribute("link") ? `stack-critters-3d#gene=${geneB64(resolved)}` : "";
      const wrap = (inner) => (a("say") ? `<span class="sf-bubble">${esc(a("say"))}</span>` : "") +
        (href ? `<a href="${href}" title="Open in the 3D critter builder">${inner}</a>` : inner);
      if (this._live) { this._live.stop(); this._live = null; }
      if (!this.hasAttribute("still")) {
        if (document.fonts) await document.fonts.ready.catch(() => {});
        // a clip for this state (this app's tokens.json "stateMoves", or the move attribute), if it has one
        const mv = a("move") ?? (stateMoves[opts.name] || {})[mood];
        let clip = null;
        if (mv && mv !== "none") clip = await loadMoves().then((d) => d.clips[mv] || null, (e) => { console.warn("sf-critter3d moves", e); return null; });
        if (n !== this._n) return;
        let c;
        try { c = new LiveCritter(resolved, mood, faceStr, VIEWS[opts.view] ? opts.view : "three-quarter", size, clip, a("say") || ""); } catch (e) { console.warn("sf-critter3d", e); return; }
        if (clip) this.dataset.move = mv; else delete this.dataset.move;
        this.innerHTML = wrap(`<span class="sf-critter3d-box" role="img" aria-label="${esc(label)}" style="width:${c.box.w}px;height:${c.box.h}px"></span>`);
        const boxEl = this.querySelector(".sf-critter3d-box");
        boxEl.append(c.canvas); this._live = c; c.start(boxEl);
        return;
      }
      let r;
      try { r = await critterPNG(opts); } catch (e) { console.warn("sf-critter3d", e); return; }
      if (n !== this._n) return; // a newer render started meanwhile
      const img = `<img class="sf-critter3d-img" data-mood="${esc(mood)}" src="${r.url}" height="${size}" width="${Math.round(size * r.w / r.h)}" alt="${esc(label)}" draggable="false">`;
      this.innerHTML = wrap(img);
    }
    disconnectedCallback() { if (this._live) { this._live.stop(); this._live = null; } this._n = (this._n || 0) + 1; }
  });
}
