// A pattern on ONE piece of a 3D critter: polka dots, sprinkles, spots, stripes, scribble (tk-c2f1), or a gradient fill.
//
// The racer's first patterns were a small texture wrapped round each piece by its UVs, so they stretched with the
// piece (wide on a squat dome, smeared over a block's sides, pinched at a ball's poles). Here nothing is wrapped:
// the pattern lives on the piece's own surface, measured in metres in the piece's frame.
//   dots, spots, sprinkles: centres are scattered over the surface itself (area-even, never closer than a spacing),
//     and each is drawn as everything on the surface within its radius (or, for a sprinkle, within its radius of a
//     short segment lying on the surface). So a dot is round and the same size on a ball, a block's corner or a star.
//     Each is drawn only on the few surface triangles near it (the piece is cut into small triangles first), so a
//     phone draws hundreds of them easily.
//   stripes: parallel planes through the piece; a stripe's width is kept the same across the surface (a band's
//     distance from its middle is measured along the surface, not along the stripe direction).
//   scribble: contour lines of 3D noise, the same line width everywhere (by the noise's slope along the surface).
//   gradient: a fill, not marks: soft pastel colours (tokens.json critter.gradient) blended over the whole piece by 3D noise
//     in the piece's frame, with film grain on top (Al's colour trial, Dec 2026). The seed picks where the colours fall and
//     which one leads, so each piece of a critter gets its own blend; it covers the piece's own colour, so on the face's
//     piece the face's ink is chosen against the gradient's colours (gradientInk) and there is no halo.
// The pattern goes on top of the piece as its own mesh (the piece stays as it is), under the face decal.
//
//   import { addPattern } from "./pattern3d.js";
//   const rig = buildRig(gene);  const pat = addPattern(rig, 0, { type: "dots", ink: ["#ffffff"], scale: 1, seed: 7 });
//   pat.dispose();   // takes it off again
//
// Spec: { type: dots|sprinkles|spots|stripes|scribble|gradient, ink: [colour, ...] (1-3; a gradient's colours, 2-5,
//         default tokens.json critter.gradient), scale (1 = default size; a gradient's blend size),
//         density (1 = default, how many / how close; a gradient: how crisply one colour gives way to the next),
//         seed, angle (stripes: degrees from horizontal), grain (gradient: film grain, default 0.08, 0 for none),
//         faceHalo (default true: on the face's piece, the face gets a border in the piece's colour; never with a gradient) }
//
// Every piece at once (a fill for the whole critter, each piece seeded on its own): addFill(rig, { type: "gradient" }, gene.seed),
// which critter3d.js buildRig does for a gene with a `fill`, and <sf-critter3d fill="gradient"> for any critter.
import * as THREE from "https://cdn.jsdelivr.net/npm/three@0.128.0/build/three.module.js";
import { rng } from "./critter.js";
import { CRITTER } from "./sf.js";
import { pieceGeometries, placeOf, boneOf } from "./critter3d.js";

export const PATTERNS = ["dots", "sprinkles", "spots", "stripes", "scribble", "gradient"];
export const PATTERN_LABEL = { dots: "Polka dots", sprinkles: "Sprinkles", spots: "Spots", stripes: "Stripes", scribble: "Scribble", gradient: "Gradient" };
// sizes in metres at scale 1 (a critter part is about 0.4-0.8 m across)
const SIZE = {
  dots: { r: 0.032, gap: 2.9 },            // radius; centres at least gap x r apart
  spots: { r: 0.075, gap: 2.5 },
  sprinkles: { r: 0.0105, len: 0.055, gap: 0.052 }, // half width, length, spacing
  stripes: { period: 0.11, width: 0.045 },
  scribble: { freq: 6, width: 0.01, levels: 2 },
  gradient: { freq: 1.25, sharp: 2.6, grain: 0.06 }, // noise frequency (1/m: a sweep or two across a piece), crispness, grain
};
export const GRADIENT = CRITTER.gradient || ["#F7A3C0", "#45AEDB", "#F5DE5C", "#B5E35A", "#F7F2EF"];

// ---------------------------------------------------------------- face ink on a gradient
// WCAG relative luminance and contrast ratio of "#rrggbb" colours
const lum = (c) => { const n = parseInt(String(c).replace("#", ""), 16), f = (v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; };
  return 0.2126 * f(n >> 16 & 255) + 0.7152 * f(n >> 8 & 255) + 0.0722 * f(n & 255); };
export const contrast = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };
/** The face's ink on a gradient: the critter's dark or light face colour, whichever keeps the most contrast against its worst colour. */
export function gradientInk(stops = GRADIENT) {
  const worst = (ink) => Math.min(...stops.map((c) => contrast(ink, c)));
  return worst("#0d0d0d") >= worst("#ffffff") ? "#0d0d0d" : "#ffffff";
}
const toCol = (c) => new THREE.Color(typeof c === "number" ? c : String(c));

// ---------------------------------------------------------------- the piece's surface, in its own frame
// All its triangles (pieceGeometries, merged, non-indexed), cut until no edge is longer than maxEdge.
function surface(p, w, h, maxEdge) {
  const src = [];
  for (const q of pieceGeometries(p, w, h).parts) { const g = q.g.index ? q.g.toNonIndexed() : q.g; src.push(g.attributes.position.array); q.g.dispose(); if (g !== q.g) g.dispose(); }
  const out = [], m2 = maxEdge * maxEdge;
  const d2 = (a, b) => (a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2 + (a[2] - b[2]) ** 2, mid = (a, b) => [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2, (a[2] + b[2]) / 2];
  const cut = (a, b, c, depth) => {
    const ab = d2(a, b), bc = d2(b, c), ca = d2(c, a), mx = Math.max(ab, bc, ca);
    if (mx <= m2 || depth > 9) { out.push(a, b, c); return; }
    // split the longest edge: keeps the triangles from going thin
    if (mx === ab) { const m = mid(a, b); cut(a, m, c, depth + 1); cut(m, b, c, depth + 1); }
    else if (mx === bc) { const m = mid(b, c); cut(a, b, m, depth + 1); cut(a, m, c, depth + 1); }
    else { const m = mid(c, a); cut(a, b, m, depth + 1); cut(m, b, c, depth + 1); }
  };
  for (const A of src) for (let i = 0; i < A.length; i += 9) {
    const a = [A[i], A[i + 1], A[i + 2]], b = [A[i + 3], A[i + 4], A[i + 5]], c = [A[i + 6], A[i + 7], A[i + 8]];
    if (d2(a, b) < 1e-14 || d2(b, c) < 1e-14 || d2(c, a) < 1e-14) continue; // degenerate (lathe poles)
    cut(a, b, c, 0);
  }
  // per triangle: centroid, normal, area
  const n = out.length / 3, cen = new Float32Array(n * 3), nor = new Float32Array(n * 3), area = new Float32Array(n);
  for (let t = 0; t < n; t++) {
    const [a, b, c] = [out[t * 3], out[t * 3 + 1], out[t * 3 + 2]];
    const ux = b[0] - a[0], uy = b[1] - a[1], uz = b[2] - a[2], vx = c[0] - a[0], vy = c[1] - a[1], vz = c[2] - a[2];
    let nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx; const l = Math.hypot(nx, ny, nz) || 1;
    area[t] = l / 2; nx /= l; ny /= l; nz /= l;
    nor.set([nx, ny, nz], t * 3); cen.set([(a[0] + b[0] + c[0]) / 3, (a[1] + b[1] + c[1]) / 3, (a[2] + b[2] + c[2]) / 3], t * 3);
  }
  return { tri: out, n, cen, nor, area };
}

// a uniform grid over points, for "what is near here"
function grid(cell) {
  const m = new Map(), k = (x, y, z) => `${Math.floor(x / cell)},${Math.floor(y / cell)},${Math.floor(z / cell)}`;
  return {
    add(x, y, z, v) { const key = k(x, y, z); (m.get(key) || m.set(key, []).get(key)).push(v); },
    near(x, y, z, r, f) {
      const s = Math.ceil(r / cell), cx = Math.floor(x / cell), cy = Math.floor(y / cell), cz = Math.floor(z / cell);
      for (let i = -s; i <= s; i++) for (let j = -s; j <= s; j++) for (let l = -s; l <= s; l++) { const a = m.get(`${cx + i},${cy + j},${cz + l}`); if (a) for (const v of a) if (f(v) === false) return false; }
      return true;
    },
  };
}

// centres on the surface, area-even, none closer than `gap` (dart throwing over area-weighted candidates)
function scatter(S, gap, rand, max = 600) {
  const cum = new Float64Array(S.n); let tot = 0;
  for (let t = 0; t < S.n; t++) { tot += S.area[t]; cum[t] = tot; }
  const G = grid(gap), pts = [], tries = Math.min(40000, Math.ceil(tot / (gap * gap) * 30) + 200);
  for (let k = 0; k < tries && pts.length < max; k++) {
    let lo = 0, hi = S.n - 1; const x = rand() * tot;
    while (lo < hi) { const m = (lo + hi) >> 1; if (cum[m] < x) lo = m + 1; else hi = m; }
    const t = lo, [a, b, c] = [S.tri[t * 3], S.tri[t * 3 + 1], S.tri[t * 3 + 2]];
    let u = rand(), v = rand(); if (u + v > 1) { u = 1 - u; v = 1 - v; }
    const p = [0, 1, 2].map((i) => a[i] + (b[i] - a[i]) * u + (c[i] - a[i]) * v);
    if (!G.near(p[0], p[1], p[2], gap, (q) => (q.p[0] - p[0]) ** 2 + (q.p[1] - p[1]) ** 2 + (q.p[2] - p[2]) ** 2 >= gap * gap ? undefined : false)) continue;
    const it = { p, n: [S.nor[t * 3], S.nor[t * 3 + 1], S.nor[t * 3 + 2]] }; pts.push(it); G.add(p[0], p[1], p[2], it);
  }
  return pts;
}

// ---------------------------------------------------------------- shaders
const VERT = `
attribute vec4 aC; attribute vec4 aT; attribute vec4 aN; attribute vec3 aCol;
varying vec3 vP; varying vec3 vN; varying vec4 vC; varying vec4 vT; varying vec4 vNn; varying vec3 vCol;
void main() { vP = position; vN = normal; vC = aC; vT = aT; vNn = aN; vCol = aCol;
  gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }`;
// Ashima/webgl-noise 3D simplex noise (MIT, Ian McEwan, Ashima Arts)
const NOISE = `
vec3 mod289(vec3 x){return x-floor(x*(1.0/289.0))*289.0;} vec4 mod289(vec4 x){return x-floor(x*(1.0/289.0))*289.0;}
vec4 permute(vec4 x){return mod289(((x*34.0)+1.0)*x);} vec4 taylorInvSqrt(vec4 r){return 1.79284291400159-0.85373472095314*r;}
float snoise(vec3 v){const vec2 C=vec2(1.0/6.0,1.0/3.0);const vec4 D=vec4(0.0,0.5,1.0,2.0);
vec3 i=floor(v+dot(v,C.yyy));vec3 x0=v-i+dot(i,C.xxx);vec3 g=step(x0.yzx,x0.xyz);vec3 l=1.0-g;vec3 i1=min(g.xyz,l.zxy);vec3 i2=max(g.xyz,l.zxy);
vec3 x1=x0-i1+C.xxx;vec3 x2=x0-i2+C.yyy;vec3 x3=x0-D.yyy;i=mod289(i);
vec4 p=permute(permute(permute(i.z+vec4(0.0,i1.z,i2.z,1.0))+i.y+vec4(0.0,i1.y,i2.y,1.0))+i.x+vec4(0.0,i1.x,i2.x,1.0));
float n_=0.142857142857;vec3 ns=n_*D.wyz-D.xzx;vec4 j=p-49.0*floor(p*ns.z*ns.z);vec4 x_=floor(j*ns.z);vec4 y_=floor(j-7.0*x_);
vec4 x=x_*ns.x+ns.yyyy;vec4 y=y_*ns.x+ns.yyyy;vec4 h=1.0-abs(x)-abs(y);vec4 b0=vec4(x.xy,y.xy);vec4 b1=vec4(x.zw,y.zw);
vec4 s0=floor(b0)*2.0+1.0;vec4 s1=floor(b1)*2.0+1.0;vec4 sh=-step(h,vec4(0.0));vec4 a0=b0.xzyw+s0.xzyw*sh.xxyy;vec4 a1=b1.xzyw+s1.xzyw*sh.zzww;
vec3 p0=vec3(a0.xy,h.x);vec3 p1=vec3(a0.zw,h.y);vec3 p2=vec3(a1.xy,h.z);vec3 p3=vec3(a1.zw,h.w);
vec4 norm=taylorInvSqrt(vec4(dot(p0,p0),dot(p1,p1),dot(p2,p2),dot(p3,p3)));p0*=norm.x;p1*=norm.y;p2*=norm.z;p3*=norm.w;
vec4 m=max(0.6-vec4(dot(x0,x0),dot(x1,x1),dot(x2,x2),dot(x3,x3)),0.0);m=m*m;
return 42.0*dot(m*m,vec4(dot(p0,x0),dot(p1,x1),dot(p2,x2),dot(p3,x3)));}`;
// d: signed distance (m) from the ink's edge, < 0 inside; smoothed over a pixel
const EDGE = `float ink(float d){ float aa = max(fwidth(d) * 0.75, 1e-5); return 1.0 - smoothstep(-aa, aa, d); }`;
const FRAG = {
  // one dot/spot/sprinkle per instance: aC = centre + radius, aT = tangent + length (sprinkles), aN = normal + wobble phase
  marks: `
uniform float uWobble;
varying vec3 vP; varying vec4 vC; varying vec4 vT; varying vec4 vNn; varying vec3 vCol;
${EDGE}
void main() {
  vec3 d = vP - vC.xyz; float r = vC.w, len = vT.w, dist;
  if (len > 0.0) { float s = clamp(dot(d, vT.xyz), -len * 0.5, len * 0.5); dist = length(d - vT.xyz * s) - r; }
  else {
    dist = length(d);
    if (uWobble > 0.0) { vec3 b = cross(vNn.xyz, vT.xyz); float a = atan(dot(d, b), dot(d, vT.xyz)), ph = vNn.w;
      r *= 1.0 + uWobble * (0.55 * sin(2.0 * a + ph) + 0.3 * sin(3.0 * a + ph * 1.7) + 0.15 * sin(5.0 * a + ph * 2.3)); }
    dist -= r;
  }
  float al = ink(dist); if (al < 0.01) discard;
  gl_FragColor = vec4(vCol, al);
}`,
  stripes: `
uniform vec3 uDir; uniform float uPeriod; uniform float uHalf; uniform vec3 uInk[3]; uniform int uInks;
varying vec3 vP; varying vec3 vN;
${EDGE}
void main() {
  vec3 n = normalize(vN); float w = dot(vP, uDir) / uPeriod;
  float a = abs(fract(w) - 0.5) * uPeriod;                       // along uDir, from the stripe's middle
  float t = length(uDir - n * dot(uDir, n));                      // how much of uDir runs along the surface here
  float al = ink(a / max(t, 0.02) - uHalf);                       // ... so the distance along the surface
  if (al < 0.01) discard;
  int k = int(mod(floor(w), float(uInks)));             // stripe n is centred on w = n + 0.5
  vec3 c = k == 0 ? uInk[0] : k == 1 ? uInk[1] : uInk[2];
  gl_FragColor = vec4(c, al);
}`,
  scribble: `
uniform float uFreq; uniform float uHalf; uniform float uLevels; uniform vec3 uSeed; uniform vec3 uInk[3]; uniform int uInks;
varying vec3 vP; varying vec3 vN;
${NOISE}
${EDGE}
// distance (m, along the surface) to the nearest contour line of one noise field
float lines(vec3 p, vec3 n, vec3 off) {
  vec3 q = p * uFreq + off; float e = 0.02, v = snoise(q);
  vec3 g = vec3(snoise(q + vec3(e, 0, 0)) - v, snoise(q + vec3(0, e, 0)) - v, snoise(q + vec3(0, 0, e)) - v) / e * uFreq;
  g -= n * dot(g, n);                                             // slope along the surface
  float f = v * uLevels; float a = abs(f - floor(f + 0.5)) / uLevels;
  return a / max(length(g), 1e-3);
}
void main() {
  vec3 n = normalize(vN);
  float d1 = lines(vP, n, uSeed), d2 = lines(vP * 1.37, n, uSeed.zxy + 17.0) * 1.37;
  float a1 = ink(d1 - uHalf), a2 = ink(d2 - uHalf);
  float al = max(a1, a2); if (al < 0.01) discard;
  vec3 c = (a2 > a1 && uInks > 1) ? uInk[1] : uInk[0];
  gl_FragColor = vec4(c, al);
}`,
  gradient: `
uniform vec3 uStop[5]; uniform int uStops; uniform float uFreq; uniform float uSharp; uniform float uBias[5]; uniform vec3 uSeed; uniform float uGrain;
varying vec3 vP;
${NOISE}
float grain(vec2 p) { vec3 q = fract(vec3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
void main() {
  vec3 q = vP * uFreq + uSeed;
  q += 0.35 * vec3(snoise(q * 0.6 + 11.0), snoise(q * 0.6 + 23.0), snoise(q * 0.6 + 37.0)); // a slow warp: the blends curl
  vec3 acc = vec3(0.0); float ws = 0.0;
  for (int i = 0; i < 5; i++) {
    if (i >= uStops) break;
    float w = exp(uSharp * (snoise(q + vec3(float(i) * 7.31, float(i) * 3.17, float(i) * 5.73)) + uBias[i]));
    acc += uStop[i] * uStop[i] * w; ws += w;                       // blended squared (near linear light), so a blend
  }                                                                 // goes through a light tint, not a grey
  vec3 c = sqrt(acc / ws) + (grain(gl_FragCoord.xy) - 0.5) * uGrain;
  gl_FragColor = vec4(clamp(c, 0.0, 1.0), 1.0);
}`,
};
const material = (frag, uniforms = {}) => new THREE.ShaderMaterial({
  vertexShader: VERT, fragmentShader: frag, uniforms, transparent: true, depthWrite: false,
  polygonOffset: true, polygonOffsetFactor: -1, polygonOffsetUnits: -1, extensions: { derivatives: true },
});

// ---------------------------------------------------------------- building it
/** The pattern as a mesh, in the piece's own frame (base at y = 0, metres): piece p at w x h metres. */
export function patternMesh(p, w, h, spec = {}) {
  const type = PATTERNS.includes(spec.type) ? spec.type : "dots", sc = Math.max(0.2, +spec.scale || 1), dens = Math.max(0.2, +spec.density || 1);
  const ink = (spec.ink && spec.ink.length ? spec.ink : ["#ffffff"]).slice(0, 3).map(toCol), rand = rng((+spec.seed || 1) * 2654435761);
  const g = new THREE.BufferGeometry();
  let mat;
  if (type === "gradient") {
    const S = surface(p, w, h, 1e9), z = SIZE.gradient;
    g.setAttribute("position", new THREE.BufferAttribute(new Float32Array(S.tri.flat()), 3));
    const stops = (spec.ink && spec.ink.length >= 2 ? spec.ink : GRADIENT).slice(0, 5).map(toCol);
    // from the seed: one colour leads on this piece, two more sweep through it, the rest stay out (as the trial's blocks:
    // two or three colours each, not all five in small patches)
    // a near-white (cream) never leads: in the trial white is a highlight between colours, and leading it washes a piece out
    const chroma = (c) => Math.max(c.r, c.g, c.b) - Math.min(c.r, c.g, c.b);
    const order = stops.map((c, i) => [rand() + (chroma(c) < 0.15 ? 1 : 0), i]).sort((a, b) => a[0] - b[0]).map((x) => x[1]);
    const bias = [0, 1, 2, 3, 4].map((i) => { const r = order.indexOf(i); return r === 0 ? 0.6 : r < 3 ? 0.15 + rand() * 0.15 : -0.9; });
    mat = material(FRAG.gradient, {
      uStop: { value: [0, 1, 2, 3, 4].map((i) => stops[i % stops.length]) }, uStops: { value: stops.length },
      uFreq: { value: z.freq / sc }, uSharp: { value: z.sharp * dens }, uBias: { value: bias },
      uSeed: { value: new THREE.Vector3(rand() * 200, rand() * 200, rand() * 200) }, uGrain: { value: spec.grain != null ? Math.max(0, +spec.grain) : z.grain },
    });
    const mesh = new THREE.Mesh(g, mat); mesh.userData.stops = stops.length;
    return mesh;
  }
  if (type === "stripes" || type === "scribble") {
    const S = surface(p, w, h, 1e9), pos = new Float32Array(S.tri.length * 3), nor = new Float32Array(S.tri.length * 3);
    S.tri.forEach((v, i) => { pos.set(v, i * 3); nor.set([S.nor[(i / 3 | 0) * 3], S.nor[(i / 3 | 0) * 3 + 1], S.nor[(i / 3 | 0) * 3 + 2]], i * 3); });
    g.setAttribute("position", new THREE.BufferAttribute(pos, 3)); g.setAttribute("normal", new THREE.BufferAttribute(nor, 3));
    const inks = [0, 1, 2].map((i) => ink[i % ink.length]), u = { uInk: { value: inks }, uInks: { value: ink.length } };
    if (type === "stripes") {
      const a = (+spec.angle || 0) * Math.PI / 180, st = SIZE.stripes, period = st.period * sc / Math.sqrt(dens);
      Object.assign(u, { uDir: { value: new THREE.Vector3(-Math.sin(a), Math.cos(a), 0) }, uPeriod: { value: period }, uHalf: { value: Math.min(st.width * sc / 2, period * 0.45) } });
      mat = material(FRAG.stripes, u);
    } else {
      const s = SIZE.scribble;
      Object.assign(u, { uFreq: { value: s.freq / sc }, uHalf: { value: s.width * sc / 2 }, uLevels: { value: s.levels * dens }, uSeed: { value: new THREE.Vector3(rand() * 200, rand() * 200, rand() * 200) } });
      mat = material(FRAG.scribble, u);
    }
    return new THREE.Mesh(g, mat);
  }
  // marks: scatter centres over the surface, then give each the triangles within its reach
  const z = SIZE[type], wob = type === "spots";
  const reach0 = type === "sprinkles" ? (z.len / 2 + z.r) * sc : z.r * sc * (wob ? 2.1 : 1.05);
  const edge = Math.max(0.008, reach0 * 0.9), S = surface(p, w, h, edge);
  const gap = type === "sprinkles" ? z.gap * sc / Math.sqrt(dens) : z.r * sc * z.gap / Math.sqrt(dens);
  const pts = scatter(S, gap, rand);
  const TG = grid(Math.max(reach0, 0.01)); for (let t = 0; t < S.n; t++) TG.add(S.cen[t * 3], S.cen[t * 3 + 1], S.cen[t * 3 + 2], t);
  const P = [], N = [], C = [], T = [], NN = [], COL = [];
  const up = new THREE.Vector3(), tv = new THREE.Vector3(), nv = new THREE.Vector3();
  pts.forEach((m, i) => {
    nv.set(...m.n);
    // a tangent: random for sprinkles (each lies its own way) and for spots' wobble
    up.set(rand() - 0.5, rand() - 0.5, rand() - 0.5); tv.copy(up).sub(nv.clone().multiplyScalar(up.dot(nv))); if (tv.lengthSq() < 1e-8) tv.set(1, 0, 0).cross(nv); tv.normalize();
    const r = type === "sprinkles" ? z.r * sc : z.r * sc * (wob ? 0.7 + rand() * 0.6 : 1), len = type === "sprinkles" ? z.len * sc * (0.75 + rand() * 0.5) : 0;
    const reach = (len ? len / 2 + r : r * (wob ? 2 : 1)) + edge, // + an edge: a triangle whose centroid is out of reach can still reach in
      col = type === "sprinkles" ? ink[(rand() * ink.length) | 0] : ink[i % ink.length], ph = rand() * 6.283;
    TG.near(m.p[0], m.p[1], m.p[2], reach, (t) => {
      if ((S.cen[t * 3] - m.p[0]) ** 2 + (S.cen[t * 3 + 1] - m.p[1]) ** 2 + (S.cen[t * 3 + 2] - m.p[2]) ** 2 > reach * reach) return;
      // only the side the mark is on: not the far wall of a thin piece
      if (S.nor[t * 3] * nv.x + S.nor[t * 3 + 1] * nv.y + S.nor[t * 3 + 2] * nv.z < -0.2) return;
      for (let k = 0; k < 3; k++) {
        P.push(...S.tri[t * 3 + k]); N.push(S.nor[t * 3], S.nor[t * 3 + 1], S.nor[t * 3 + 2]);
        C.push(m.p[0], m.p[1], m.p[2], r); T.push(tv.x, tv.y, tv.z, len); NN.push(nv.x, nv.y, nv.z, ph); COL.push(col.r, col.g, col.b);
      }
    });
  });
  const A = (arr, n) => new THREE.BufferAttribute(new Float32Array(arr), n);
  g.setAttribute("position", A(P, 3)); g.setAttribute("normal", A(N, 3)); g.setAttribute("aC", A(C, 4)); g.setAttribute("aT", A(T, 4)); g.setAttribute("aN", A(NN, 4)); g.setAttribute("aCol", A(COL, 3));
  mat = material(FRAG.marks, { uWobble: { value: wob ? 0.22 : 0 } });
  const mesh = new THREE.Mesh(g, mat); mesh.userData.marks = pts.length;
  return mesh;
}

/**
 * Puts a pattern on one piece of a rig from critter3d.js buildRig: key is a parts index or "top" (the hat).
 * The mesh hangs off that piece's bone, so it moves with the piece. Returns the mesh; mesh.dispose() takes it off.
 */
export function addPattern(rig, key, spec) {
  const l = key === "top" ? rig.topL : rig.L[+key];
  if (!l) return null;
  const mesh = patternMesh(l.p, l.w, l.h, spec), bone = rig.B[boneOf(key)];
  rig.root.updateMatrixWorld(true);
  // bind pose: root space -> the bone's space, then where the piece sits in root space
  const rootInv = new THREE.Matrix4().copy(rig.root.matrixWorld).invert();
  const boneInRoot = new THREE.Matrix4().multiplyMatrices(rootInv, bone.matrixWorld);
  mesh.matrixAutoUpdate = false; mesh.matrix.copy(boneInRoot.invert().multiply(placeOf(l)));
  mesh.renderOrder = 1; mesh.frustumCulled = false; bone.add(mesh);
  // the face sits on this piece: give it a halo in the piece's colour, so the pattern stops short of the eyes and mouth
  // (spec.faceHalo: false to leave it off)
  const face = key !== "top" && +key === rig.faceIdx, gradient = spec.type === "gradient";
  const onFace = face && !gradient && rig.setFaceHalo && spec.faceHalo !== false;
  if (onFace) rig.setFaceHalo(l.p.color);
  // a gradient hides the piece's colour: the face's ink goes by the gradient's colours instead
  const inked = face && gradient && rig.setFaceInk;
  if (inked) rig.setFaceInk(spec.faceInk || gradientInk(spec.ink && spec.ink.length >= 2 ? spec.ink.slice(0, 5) : GRADIENT));
  mesh.dispose = () => { bone.remove(mesh); mesh.geometry.dispose(); mesh.material.dispose(); if (onFace) rig.setFaceHalo(null); if (inked) rig.setFaceInk(null); };
  return mesh;
}

/**
 * A fill on every piece of a rig, the hat too: fill is a spec (or just its type, "gradient"), and each piece gets its own
 * seed from `seed` (the gene's), so a critter's pieces differ and the same critter always gets the same fill.
 * Returns { meshes, dispose }.
 */
export function addFill(rig, fill, seed = 1) {
  const spec = typeof fill === "string" ? { type: fill } : { ...fill }, base = (+spec.seed || +seed || 1) >>> 0;
  const keys = rig.L.map((_, i) => i).concat(rig.topL ? ["top"] : []);
  const meshes = keys.map((k, i) => addPattern(rig, k, { ...spec, seed: (Math.imul(base, 2654435761) ^ Math.imul(i + 1, 40503)) >>> 0 || 1 })).filter(Boolean);
  return { meshes, dispose: () => meshes.forEach((m) => m.dispose()) };
}
