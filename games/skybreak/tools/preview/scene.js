// Draws a snapshot of the simulated world with three.js: an approximation of
// how Roblox lights and textures it, good enough to judge layout, silhouettes,
// proportions and colors. It is not Roblox's renderer.
import * as THREE from 'three';

const STUDS = 4; // terrain voxel size, same as Roblox

// how each Roblox material is faked: [kind, roughness, metalness]
const KINDS = { plain: 0, grain: 1, brick: 2, planks: 3, corrugated: 4, metal: 5, diamond: 6, fabric: 7, rock: 8, strata: 9, sand: 10, grass: 11, tiles: 12, neon: 13, glass: 14, asphalt: 15, wood: 16, water: 17 };
const MATERIALS = {
  Plastic: ['plain', 0.6, 0], SmoothPlastic: ['plain', 0.45, 0], Neon: ['neon', 1, 0], Glass: ['glass', 0.08, 0.1], ForceField: ['glass', 0.3, 0],
  Concrete: ['grain', 0.92, 0], Plaster: ['grain', 0.95, 0], Cardboard: ['grain', 0.95, 0], Asphalt: ['asphalt', 0.95, 0], Pavement: ['tiles', 0.9, 0],
  Brick: ['brick', 0.9, 0], ClayRoofTiles: ['corrugated', 0.85, 0], RoofShingles: ['brick', 0.9, 0], CeramicTiles: ['tiles', 0.4, 0],
  Wood: ['wood', 0.8, 0], WoodPlanks: ['planks', 0.85, 0], Metal: ['metal', 0.45, 0.6], CorrodedMetal: ['rock', 0.85, 0.3], DiamondPlate: ['diamond', 0.45, 0.6], Foil: ['metal', 0.25, 0.8],
  Fabric: ['fabric', 0.95, 0], Leather: ['grain', 0.6, 0], Carpet: ['fabric', 1, 0], Rubber: ['plain', 0.85, 0],
  Slate: ['rock', 0.9, 0], Rock: ['rock', 0.92, 0], Granite: ['grain', 0.7, 0], Marble: ['grain', 0.35, 0], Basalt: ['rock', 0.92, 0], Cobblestone: ['tiles', 0.95, 0], Pebble: ['tiles', 0.95, 0], CrackedLava: ['rock', 0.9, 0],
  Limestone: ['strata', 0.92, 0], Sandstone: ['strata', 0.92, 0], Salt: ['grain', 0.9, 0], Sand: ['sand', 0.97, 0], Ground: ['sand', 0.97, 0], Mud: ['sand', 0.85, 0], Snow: ['grain', 0.9, 0], Ice: ['glass', 0.2, 0], Glacier: ['rock', 0.5, 0],
  Grass: ['grass', 0.97, 0], LeafyGrass: ['grass', 0.97, 0], Water: ['water', 0.08, 0],
};

const NOISE = /* glsl */ `
float hash(vec3 p){ p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float vnoise(vec3 x){ vec3 i = floor(x), f = fract(x); f = f*f*(3.0-2.0*f);
  return mix(mix(mix(hash(i), hash(i+vec3(1,0,0)), f.x), mix(hash(i+vec3(0,1,0)), hash(i+vec3(1,1,0)), f.x), f.y),
             mix(mix(hash(i+vec3(0,0,1)), hash(i+vec3(1,0,1)), f.x), mix(hash(i+vec3(0,1,1)), hash(i+vec3(1,1,1)), f.x), f.y), f.z); }
float fbm(vec3 p){ float a = 0.5, s = 0.0; for (int i = 0; i < 4; i++) { s += a * vnoise(p); p = p * 2.03 + 7.1; a *= 0.5; } return s; }
// p: studs in the part's own frame, w: studs in the world, n: the part's own normal
vec4 surface(float kind, vec3 p, vec3 w, vec3 n, float fade){
  vec3 an = abs(n);
  vec2 uv = an.y > max(an.x, an.z) ? p.xz : (an.x > an.z ? p.zy : p.xy);
  float shade = 1.0, h = 0.0;
  if (kind < 0.5) { shade = 1.0; }
  else if (kind < 1.5) { float g = fbm(p * 0.35 + 3.0); float f = vnoise(p * 9.0); shade = 0.86 + 0.2 * g + 0.07 * (f - 0.5) * fade; h = f * 0.05 * fade; }
  else if (kind < 2.5) { vec2 b = uv / vec2(1.6, 0.55); float row = floor(b.y); b.x += mod(row, 2.0) * 0.5; vec2 c = fract(b); float m = step(0.06, c.x) * step(0.12, c.y); float v = hash(vec3(floor(b), 1.0)); shade = mix(mix(0.9, 1.0, 0.5), m > 0.5 ? 0.8 + 0.32 * v : 1.18, fade); h = m * 0.12 * fade; }
  else if (kind < 3.5) { float b = uv.x / 1.1; float c = fract(b); float m = smoothstep(0.0, 0.07, c) * smoothstep(1.0, 0.93, c); float v = hash(vec3(floor(b), 2.0, 5.0)); float g = vnoise(vec3(uv.x * 6.0, uv.y * 0.7, floor(b))); shade = mix(0.9, (0.72 + 0.28 * m) * (0.82 + 0.26 * v + 0.12 * g), fade); h = m * 0.1 * fade; }
  else if (kind < 4.5) { float s = sin(uv.x * 6.2831 / 1.3); shade = 0.9 + 0.14 * s * fade; shade *= 0.88 + 0.2 * fbm(p * 0.3); h = s * 0.1 * fade; }
  else if (kind < 5.5) { shade = 0.86 + 0.22 * fbm(p * 0.45) + 0.05 * (vnoise(vec3(uv.x * 1.0, uv.y * 24.0, 1.0)) - 0.5) * fade; }
  else if (kind < 6.5) { vec2 q = uv * 1.6; float d = abs(sin(q.x * 3.14)) * abs(sin(q.y * 3.14)); shade = 0.86 + 0.24 * smoothstep(0.5, 0.9, d) * fade; h = smoothstep(0.5, 0.9, d) * 0.07 * fade; }
  else if (kind < 7.5) { float weave = sin(uv.x * 40.0) * sin(uv.y * 40.0); shade = 0.9 + 0.12 * fbm(p * 2.2) + 0.05 * weave * fade * fade; }
  else if (kind < 8.5) { float g = fbm(w * 0.22); float c = fbm(w * 0.9 + 4.0); float r = 1.0 - abs(2.0 * vnoise(w * 0.35 + 9.0) - 1.0); shade = 0.62 + 0.45 * g + 0.22 * c - 0.2 * smoothstep(0.86, 1.0, r); h = (g * 1.1 + c * 0.35) * 0.9; }
  else if (kind < 9.5) { float y = w.y + 3.0 * (fbm(vec3(w.x, w.y * 0.3, w.z) * 0.05) - 0.5); float band = vnoise(vec3(0.5, y * 0.42, 0.5)); float fine = vnoise(vec3(w.x * 0.08, y * 1.7, w.z * 0.08)); float g = fbm(w * 0.4); shade = 0.6 + 0.42 * band + 0.2 * fine + 0.22 * (g - 0.3); h = band * 0.5 + fine * 0.35 + g * 0.5; }
  else if (kind < 10.5) { float g = fbm(w * 0.06); float f = vnoise(w * 5.0); float rip = sin((w.x * 0.8 + w.z * 0.5) * 1.7 + 6.0 * fbm(w * 0.09)); shade = 0.84 + 0.26 * g + 0.05 * rip * fade + 0.06 * (f - 0.5) * fade; h = rip * 0.05 * fade; }
  else if (kind < 11.5) { float g = fbm(w * 0.12); float f = vnoise(w * vec3(6.0, 3.0, 6.0)); shade = 0.7 + 0.4 * g + 0.25 * (f - 0.5) * fade; h = f * 0.12 * fade; }
  else if (kind < 12.5) { vec2 b = uv / 2.2; vec2 c = fract(b); float m = smoothstep(0.0, 0.05, min(c.x, c.y)) * smoothstep(1.0, 0.95, max(c.x, c.y)); float v = hash(vec3(floor(b), 3.0)); shade = mix(0.95, (0.78 + 0.22 * m) * (0.9 + 0.16 * v), fade); h = m * 0.08 * fade; }
  else if (kind < 13.5) { shade = 1.0; }
  else if (kind < 14.5) { shade = 1.0; }
  else if (kind < 15.5) { float g = fbm(w * 0.1); float f = vnoise(w * 7.0); shade = 0.8 + 0.3 * g + 0.16 * (f - 0.5) * fade; h = f * 0.05 * fade; }
  else if (kind < 16.5) { float g = vnoise(vec3(uv.x * 7.0, uv.y * 0.6, 2.0)); shade = 0.82 + 0.26 * g; }
  else { shade = 0.95 + 0.1 * fbm(w * 0.2); h = 0.25 * fbm(w * 0.35); }
  return vec4(shade, h, 0.0, 0.0);
}
`;

function shaded(material, terrain) {
  material.onBeforeCompile = (s) => {
    s.vertexShader = s.vertexShader
      .replace('#include <common>', `#include <common>
        ${terrain ? 'attribute float kind; varying float vKind;' : 'uniform float kind;'}
        varying vec3 vP; varying vec3 vW; varying vec3 vN;`)
      .replace('#include <project_vertex>', `#include <project_vertex>
        ${terrain ? 'vKind = kind; vP = position; vW = position; vN = normal;' : `
        #ifdef USE_INSTANCING
          vec3 sc = vec3(length(instanceMatrix[0].xyz), length(instanceMatrix[1].xyz), length(instanceMatrix[2].xyz));
          vP = position * sc; vN = normalize(normal / sc);
          vW = (modelMatrix * instanceMatrix * vec4(position, 1.0)).xyz;
        #else
          vP = position; vW = position; vN = normal;
        #endif`}`);
    if (!terrain) s.uniforms.kind = { value: material.userData.kind };
    s.fragmentShader = s.fragmentShader
      .replace('#include <common>', `#include <common>
        ${terrain ? 'varying float vKind;' : 'uniform float kind;'}
        varying vec3 vP; varying vec3 vW; varying vec3 vN; ${NOISE}
        float gH;`)
      .replace('#include <color_fragment>', `#include <color_fragment>
        float fade = clamp(1.0 - (length(vViewPosition) - 60.0) / 160.0, 0.0, 1.0);
        vec4 surf = surface(${terrain ? 'floor(vKind + 0.5)' : 'kind'}, vP, vW, vN, fade);
        diffuseColor.rgb *= surf.x; gH = surf.y;`)
      .replace('#include <normal_fragment_maps>', `#include <normal_fragment_maps>
        { vec3 dx = dFdx(-vViewPosition), dy = dFdy(-vViewPosition);
          float hx = dFdx(gH), hy = dFdy(gH);
          vec3 r1 = cross(dy, normal), r2 = cross(normal, dx); float det = dot(dx, r1);
          vec3 g = sign(det) * (hx * r1 + hy * r2);
          normal = normalize(abs(det) * normal - g * 0.8); }`);
  };
  return material;
}

// --- shapes -----------------------------------------------------------------
function wedge() { // slope rises from -Z (bottom) to +Z (top)
  const v = [[-.5,-.5,-.5],[.5,-.5,-.5],[.5,-.5,.5],[-.5,-.5,.5],[-.5,.5,.5],[.5,.5,.5]];
  const f = [[0,1,2,3],[3,2,5,4],[0,4,5,1],[0,3,4],[1,5,2]];
  const pos = [];
  for (const q of f) for (let i = 1; i < q.length - 1; i++) for (const k of [q[0], q[i], q[i + 1]]) pos.push(...v[k]);
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
  g.computeVertexNormals();
  // every face must look outward
  const p = g.attributes.position, n = g.attributes.normal, c = new THREE.Vector3(0, -0.17, 0.17), a = new THREE.Vector3(), m = new THREE.Vector3();
  for (let i = 0; i < p.count; i += 3) {
    a.set(0, 0, 0); for (let k = 0; k < 3; k++) a.add(m.fromBufferAttribute(p, i + k)); a.divideScalar(3).sub(c);
    if (a.dot(m.fromBufferAttribute(n, i)) < 0) {
      const x = [p.getX(i + 1), p.getY(i + 1), p.getZ(i + 1)];
      p.setXYZ(i + 1, p.getX(i + 2), p.getY(i + 2), p.getZ(i + 2)); p.setXYZ(i + 2, ...x);
      for (let k = 0; k < 3; k++) n.setXYZ(i + k, -n.getX(i + k), -n.getY(i + k), -n.getZ(i + k));
    }
  }
  return g;
}
function limb() { // a rounded box, close to the smooth human body parts
  const g = new THREE.SphereGeometry(0.5, 28, 20), p = g.attributes.position, e = 0.42;
  const r = (x) => Math.sign(x) * Math.pow(Math.abs(x) * 2, e) / 2;
  for (let i = 0; i < p.count; i++) p.setXYZ(i, r(p.getX(i)) * 0.98, r(p.getY(i)), r(p.getZ(i)) * 0.98);
  g.computeVertexNormals();
  return g;
}
const SHAPES = {
  block: new THREE.BoxGeometry(1, 1, 1),
  ball: new THREE.SphereGeometry(0.5, 24, 16),
  ellipsoid: new THREE.SphereGeometry(0.5, 32, 20),
  cylinder: new THREE.CylinderGeometry(0.5, 0.5, 1, 28).rotateZ(Math.PI / 2),
  wedge: wedge(),
  corner: wedge(),
  limb: limb(),
};

// Generated meshes come with the scene, sized to a unit box like the rest.
function addMeshes(meshes) {
  for (const [name, m] of Object.entries(meshes || {})) {
    const pos = [], nor = [], [sx, sy, sz] = m.size;
    for (let i = 0; i < m.faces.length; i++) {
      const p = m.faces[i] * 3, n = m.corners[i] * 3;
      pos.push(m.points[p] / sx, m.points[p + 1] / sy, m.points[p + 2] / sz);
      const v = new THREE.Vector3(m.normals[n] * sx, m.normals[n + 1] * sy, m.normals[n + 2] * sz).normalize();
      nor.push(v.x, v.y, v.z);
    }
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
    g.setAttribute('normal', new THREE.Float32BufferAttribute(nor, 3));
    g.userData.leafy = m.leafy;
    SHAPES['mesh:' + name] = g;
  }
}

const srgb = (c) => new THREE.Color().setRGB(c[0] / 255, c[1] / 255, c[2] / 255, THREE.SRGBColorSpace);
function matrixOf(shape, size, f, out) {
  let [x, y, z] = size;
  if (shape === 'ball') x = y = z = Math.min(x, y, z);
  if (shape === 'cylinder') y = z = Math.min(y, z);
  return out.set(f[3] * x, f[4] * y, f[5] * z, f[0], f[6] * x, f[7] * y, f[8] * z, f[1], f[9] * x, f[10] * y, f[11] * z, f[2], 0, 0, 0, 1);
}

function addParts(scene, data) {
  const groups = new Map();
  for (const p of data.parts) {
    const [shape, , , , mat, transparency, reflectance] = p;
    const key = `${shape}|${mat}|${transparency > 0.02 ? transparency.toFixed(1) : 0}|${reflectance > 0.1 ? 1 : 0}`;
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(p);
  }
  const m = new THREE.Matrix4();
  for (const list of groups.values()) {
    const [shape, , , , mat, transparency, reflectance] = list[0];
    const name = data.materials[mat];
    const [kind, rough, metal] = MATERIALS[name] || ['plain', 0.7, 0];
    const see = transparency > 0.02 || name === 'ForceField';
    const material = shaded(new THREE.MeshStandardMaterial({
      roughness: reflectance > 0.1 ? 0.15 : rough, metalness: Math.max(metal, reflectance > 0.1 ? 0.35 : 0),
      transparent: see, opacity: name === 'ForceField' ? 0.25 : name === 'Glass' ? Math.max(0.35, 1 - transparency) : 1 - transparency, depthWrite: !see,
      side: shape === 'wedge' || shape === 'corner' || SHAPES[shape].userData.leafy ? THREE.DoubleSide : THREE.FrontSide,
    }), false);
    material.userData.kind = KINDS[kind];
    if (kind === 'neon') { material.emissive = new THREE.Color(1, 1, 1); material.emissiveIntensity = 0; }
    const mesh = new THREE.InstancedMesh(SHAPES[shape], material, list.length);
    list.forEach((p, i) => {
      mesh.setMatrixAt(i, matrixOf(p[0], p[1], p[2], m));
      const c = srgb(p[3]);
      if (kind === 'neon') c.multiplyScalar(3.2);
      mesh.setColorAt(i, c);
    });
    mesh.castShadow = !see && kind !== 'neon';
    mesh.receiveShadow = !see;
    mesh.frustumCulled = false;
    mesh.name = name;
    scene.add(mesh);
  }
  for (const p of data.parts) if (p[8]) addSign(scene, p);
}

const FACES = { Front: [0, 0, -1], Back: [0, 0, 1], Left: [-1, 0, 0], Right: [1, 0, 0], Top: [0, 1, 0], Bottom: [0, -1, 0] };
function addSign(scene, p) {
  const [, size, f, , , , , , sign] = p;
  const n = FACES[sign.face] || FACES.Front, side = n[0] !== 0;
  const w = side ? size[2] : size[0], h = n[1] !== 0 ? size[2] : size[1];
  const c = document.createElement('canvas');
  c.width = Math.min(1024, Math.max(64, Math.round(w * 48))); c.height = Math.min(1024, Math.max(32, Math.round(h * 48)));
  const g = c.getContext('2d');
  if (sign.back) { g.fillStyle = `rgb(${sign.back})`; g.fillRect(0, 0, c.width, c.height); }
  const lines = sign.text.split('\n').slice(0, 6);
  g.fillStyle = `rgb(${sign.color || [255, 255, 255]})`; g.textAlign = 'center'; g.textBaseline = 'middle';
  let px = c.height / lines.length * 0.72;
  g.font = `800 ${px}px sans-serif`;
  const widest = Math.max(...lines.map((l) => g.measureText(l).width));
  if (widest > c.width * 0.92) { px *= c.width * 0.92 / widest; g.font = `800 ${px}px sans-serif`; }
  lines.forEach((l, i) => g.fillText(l, c.width / 2, c.height * (i + 0.5) / lines.length));
  const t = new THREE.CanvasTexture(c); t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 4;
  const q = new THREE.Mesh(new THREE.PlaneGeometry(w, h), new THREE.MeshStandardMaterial({ map: t, transparent: !sign.back, roughness: 0.8, polygonOffset: true, polygonOffsetFactor: -2 }));
  const part = new THREE.Matrix4().set(f[3], f[4], f[5], f[0], f[6], f[7], f[8], f[1], f[9], f[10], f[11], f[2], 0, 0, 0, 1);
  const depth = (side ? size[0] : n[1] !== 0 ? size[1] : size[2]) / 2 + 0.02;
  const face = new THREE.Matrix4().lookAt(new THREE.Vector3(...n), new THREE.Vector3(), Math.abs(n[1]) ? new THREE.Vector3(0, 0, -1) : new THREE.Vector3(0, 1, 0));
  face.setPosition(n[0] * depth, n[1] * depth, n[2] * depth);
  q.matrixAutoUpdate = false; q.matrix.multiplyMatrices(part, face);
  scene.add(q);
}

// --- terrain ----------------------------------------------------------------
// Fills a voxel grid the way Roblox does (occupancy per 4 stud cell), then
// wraps it in a smooth mesh (surface nets).
function buildTerrain(data, region) {
  const fills = data.terrain;
  const lo = [region.x0, -40, region.z0].map((v) => Math.floor(v / STUDS)), hi = [region.x1, 260, region.z1].map((v) => Math.ceil(v / STUDS));
  const nx = hi[0] - lo[0], ny = hi[1] - lo[1], nz = hi[2] - lo[2];
  const occ = new Float32Array(nx * ny * nz), mat = new Uint8Array(nx * ny * nz);
  const names = [...new Set(fills.map((f) => f[3]))];
  const water = { items: [] };
  const id = (x, y, z) => x + nx * (y + ny * z);
  for (const [shape, size, f, name] of fills) {
    if (name === 'Water') { water.items.push([size, f]); continue; }
    const h = size.map((s) => s / 2), mi = names.indexOf(name);
    const ext = [0, 1, 2].map((r) => Math.abs(f[3 + r * 3]) * h[0] + Math.abs(f[4 + r * 3]) * h[1] + Math.abs(f[5 + r * 3]) * h[2] + STUDS);
    const from = [0, 1, 2].map((r) => Math.max(0, Math.floor((f[r] - ext[r]) / STUDS) - lo[r])), to = [0, 1, 2].map((r) => Math.min([nx, ny, nz][r] - 1, Math.ceil((f[r] + ext[r]) / STUDS) - lo[r]));
    const slope = 1 / Math.hypot(1 / (2 * h[1]), 1 / (2 * h[2]));
    for (let z = from[2]; z <= to[2]; z++) for (let y = from[1]; y <= to[1]; y++) for (let x = from[0]; x <= to[0]; x++) {
      const wx = (x + lo[0] + 0.5) * STUDS - f[0], wy = (y + lo[1] + 0.5) * STUDS - f[1], wz = (z + lo[2] + 0.5) * STUDS - f[2];
      const lx = wx * f[3] + wy * f[6] + wz * f[9], ly = wx * f[4] + wy * f[7] + wz * f[10], lz = wx * f[5] + wy * f[8] + wz * f[11];
      let d;
      if (shape === 'ball') d = Math.hypot(lx, ly, lz) - h[0];
      else if (shape === 'cylinder') d = Math.max(Math.hypot(ly, lz) - h[1], Math.abs(lx) - h[0]);
      else {
        d = Math.max(Math.abs(lx) - h[0], Math.abs(ly) - h[1], Math.abs(lz) - h[2]);
        if (shape === 'wedge') d = Math.max(d, (ly / (2 * h[1]) - lz / (2 * h[2])) * slope);
      }
      const o = Math.min(1, Math.max(0, 0.5 - d / STUDS));
      if (o <= 0) continue;
      const i = id(x, y, z);
      if (name === 'Air') { occ[i] = Math.min(occ[i], 1 - o); continue; }
      if (o >= occ[i]) { mat[i] = mi; occ[i] = o; } else if (o > 0.5) mat[i] = mi;
    }
  }
  const at = (x, y, z) => occ[id(x, y, z)] - 0.5;
  const vid = new Int32Array(nx * ny * nz).fill(-1);
  const pos = [], col = [], kind = [];
  const palette = names.map((n) => srgb(data.palette[n] || [150, 140, 125]));
  const kinds = names.map((n) => KINDS[(MATERIALS[n] || ['rock'])[0]]);
  const C = [[0,0,0],[1,0,0],[0,1,0],[1,1,0],[0,0,1],[1,0,1],[0,1,1],[1,1,1]];
  const E = [[0,1],[2,3],[4,5],[6,7],[0,2],[1,3],[4,6],[5,7],[0,4],[1,5],[2,6],[3,7]];
  const v = new Float32Array(8);
  for (let z = 0; z < nz - 1; z++) for (let y = 0; y < ny - 1; y++) for (let x = 0; x < nx - 1; x++) {
    let mask = 0;
    for (let k = 0; k < 8; k++) { v[k] = at(x + C[k][0], y + C[k][1], z + C[k][2]); if (v[k] > 0) mask |= 1 << k; }
    if (mask === 0 || mask === 255) continue;
    let px = 0, py = 0, pz = 0, n = 0;
    for (const [a, b] of E) {
      if ((v[a] > 0) === (v[b] > 0)) continue;
      const t = v[a] / (v[a] - v[b]);
      px += C[a][0] + t * (C[b][0] - C[a][0]); py += C[a][1] + t * (C[b][1] - C[a][1]); pz += C[a][2] + t * (C[b][2] - C[a][2]); n++;
    }
    let best = -1, bi = 0;
    for (let k = 0; k < 8; k++) if (v[k] > best) { best = v[k]; bi = k; }
    // the topmost solid cell decides the material, like grass over rock
    for (let k = 7; k >= 0; k--) if (v[k] > 0) { bi = C[k][1] >= C[bi][1] ? k : bi; }
    const m = mat[id(x + C[bi][0], y + C[bi][1], z + C[bi][2])];
    vid[id(x, y, z)] = pos.length / 3;
    pos.push((x + lo[0] + 0.5 + px / n) * STUDS, (y + lo[1] + 0.5 + py / n) * STUDS, (z + lo[2] + 0.5 + pz / n) * STUDS);
    col.push(palette[m].r, palette[m].g, palette[m].b); kind.push(kinds[m]);
  }
  const idx = [];
  const quad = (a, b, c, d, flip) => { if (a < 0 || b < 0 || c < 0 || d < 0) return; if (flip) idx.push(a, c, b, a, d, c); else idx.push(a, b, c, a, c, d); };
  for (let z = 1; z < nz - 1; z++) for (let y = 1; y < ny - 1; y++) for (let x = 1; x < nx - 1; x++) {
    const s = at(x, y, z) > 0;
    if (s !== at(x + 1, y, z) > 0) quad(vid[id(x, y - 1, z - 1)], vid[id(x, y, z - 1)], vid[id(x, y, z)], vid[id(x, y - 1, z)], !s);
    if (s !== at(x, y + 1, z) > 0) quad(vid[id(x - 1, y, z - 1)], vid[id(x - 1, y, z)], vid[id(x, y, z)], vid[id(x, y, z - 1)], !s);
    if (s !== at(x, y, z + 1) > 0) quad(vid[id(x - 1, y - 1, z)], vid[id(x, y - 1, z)], vid[id(x, y, z)], vid[id(x - 1, y, z)], !s);
  }
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
  g.setAttribute('color', new THREE.Float32BufferAttribute(col, 3));
  g.setAttribute('kind', new THREE.Float32BufferAttribute(kind, 1));
  g.setIndex(idx);
  g.computeVertexNormals();
  const mesh = new THREE.Mesh(g, shaded(new THREE.MeshStandardMaterial({ vertexColors: true, roughness: 0.95 }), true));
  mesh.castShadow = mesh.receiveShadow = true;
  mesh.name = 'terrain';
  return { mesh, water };
}

// --- light and air ----------------------------------------------------------
function sunDirection(clock, latitude) {
  // Roblox: the sun crosses the sky along X, tilted by the latitude
  const a = (clock - 6) / 12 * Math.PI, tilt = latitude * Math.PI / 180;
  return new THREE.Vector3(Math.cos(a), Math.sin(a) * Math.cos(tilt), Math.sin(a) * Math.sin(tilt)).normalize();
}

const SKY = /* glsl */ `
varying vec3 vDir; uniform vec3 sun, fog; ${NOISE}
void main(){
  vec3 d = normalize(vDir); float up = max(d.y, 0.0);
  vec3 c = mix(vec3(0.42, 0.57, 0.74), vec3(0.16, 0.30, 0.53), pow(up, 0.6));
  c = mix(fog, c, smoothstep(0.0, 0.28, d.y));
  float s = max(dot(d, sun), 0.0);
  c += vec3(1.0, 0.8, 0.55) * (pow(s, 8.0) * 0.18 + pow(s, 900.0) * 6.0);
  if (d.y > 0.03) { vec3 q = d / d.y * 1.4; float n = fbm(vec3(q.x, 3.0, q.z)) * 0.75 + fbm(vec3(q.x, 9.0, q.z) * 2.7) * 0.25; float k = smoothstep(0.47, 0.66, n) * smoothstep(0.03, 0.2, d.y); c = mix(c, vec3(0.98, 0.95, 0.9) * (0.72 + 0.4 * s), k * 0.8); }
  gl_FragColor = vec4(c, 1.0);
  #include <tonemapping_fragment>
  #include <colorspace_fragment>
}`;

window.setup = async (url, options) => {
  const data = await (await fetch(url)).json();
  const L = data.lighting;
  const renderer = new THREE.WebGLRenderer({ antialias: true, preserveDrawingBuffer: true });
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFSoftShadowMap;
  renderer.shadowMap.autoUpdate = false;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 0.92;
  document.body.appendChild(renderer.domElement);
  const scene = new THREE.Scene();
  const fog = srgb(L.fog || [200, 180, 160]).multiplyScalar(0.92);
  if (!options.studio) scene.fog = new THREE.FogExp2(fog, 0.00038 + 0.0007 * (L.density || 0));
  const dir = options.sun ? new THREE.Vector3(...options.sun).normalize() : sunDirection(L.clock, L.latitude);
  const sun = new THREE.DirectionalLight(new THREE.Color(1, 0.9, 0.76), L.brightness * 1.25);
  sun.castShadow = true;
  sun.shadow.mapSize.set(4096, 4096);
  sun.shadow.bias = -0.0004;
  sun.shadow.normalBias = 0.6;
  scene.add(sun, sun.target);
  scene.add(new THREE.HemisphereLight(new THREE.Color(0.66, 0.74, 0.88), new THREE.Color(0.62, 0.48, 0.36), 1.25));
  const sky = new THREE.Mesh(new THREE.SphereGeometry(6000, 48, 24), new THREE.ShaderMaterial({
    uniforms: { sun: { value: dir }, fog: { value: fog } }, side: THREE.BackSide, depthWrite: false, fog: false,
    vertexShader: 'varying vec3 vDir; void main(){ vDir = position; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }', fragmentShader: SKY,
  }));
  sky.renderOrder = -1;
  scene.add(sky);
  addMeshes(data.meshes);
  addParts(scene, data);
  // reflections come from the sky alone
  const pmrem = new THREE.PMREMGenerator(renderer), env = new THREE.Scene();
  env.add(sky.clone());
  scene.environment = pmrem.fromScene(env, 0, 1, 10000).texture;
  scene.environmentIntensity = 0.45;
  let triangles = 0;
  if (data.terrain.length) {
    const { mesh, water } = buildTerrain(data, options.region || { x0: -1500, x1: 1500, z0: -1500, z1: 1500 });
    scene.add(mesh);
    triangles = mesh.geometry.index.count / 3;
    for (const [size, f] of water.items) {
      const m = new THREE.Mesh(new THREE.PlaneGeometry(size[0], size[2]).rotateX(-Math.PI / 2), new THREE.MeshStandardMaterial({ color: srgb([46, 84, 88]), roughness: 0.12, metalness: 0.2, transparent: true, opacity: 0.86 }));
      m.position.set(f[0], f[1] + size[1] / 2, f[2]);
      scene.add(m);
    }
  }
  if (options.studio) {
    const floor = new THREE.Mesh(new THREE.PlaneGeometry(400, 400).rotateX(-Math.PI / 2), new THREE.MeshStandardMaterial({ color: srgb([150, 136, 118]), roughness: 0.95 }));
    floor.position.y = options.floor || -3;
    floor.receiveShadow = true;
    scene.add(floor);
    scene.background = new THREE.Color(0.32, 0.31, 0.3); sky.visible = false;
  }
  const camera = new THREE.PerspectiveCamera(60, 16 / 9, 0.5, 9000);
  window.shoot = (shot) => {
    renderer.setSize(shot.width, shot.height);
    camera.aspect = shot.width / shot.height;
    camera.fov = shot.fov || 60;
    camera.near = shot.near || 0.5;
    if (shot.frame) {
      const f = shot.frame;
      new THREE.Matrix4().set(f[3], f[4], f[5], f[0], f[6], f[7], f[8], f[1], f[9], f[10], f[11], f[2], 0, 0, 0, 1).decompose(camera.position, camera.quaternion, new THREE.Vector3());
    } else {
      camera.position.set(...shot.from); camera.up.set(0, 1, 0); camera.lookAt(...shot.at);
    }
    camera.updateProjectionMatrix();
    sky.position.copy(camera.position);
    const span = shot.span || 220, center = new THREE.Vector3(...(shot.at || shot.focus || shot.frame.slice(0, 3)));
    sun.position.copy(center).addScaledVector(dir, 900);
    sun.target.position.copy(center); sun.target.updateMatrixWorld();
    Object.assign(sun.shadow.camera, { left: -span, right: span, top: span, bottom: -span, near: 1, far: 2200 });
    sun.shadow.camera.updateProjectionMatrix();
    sun.shadow.normalBias = span / 500;
    renderer.shadowMap.needsUpdate = true;
    renderer.render(scene, camera);
    return renderer.info.render.triangles;
  };
  return { parts: data.parts.length, fills: data.terrain.length, triangles, calls: scene.children.length };
};
window.ready = true;
