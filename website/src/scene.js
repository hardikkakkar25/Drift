// The day tape in 3D: one lane per device, flat for ordinary use, standing up for drifting.
// Along x, one hour is two units, and noon is at 0.
import {
  AmbientLight, BoxGeometry, CanvasTexture, Color, DirectionalLight, Group, Mesh, MeshBasicMaterial,
  MeshStandardMaterial, PCFShadowMap, PerspectiveCamera, PlaneGeometry, Scene, ShadowMaterial,
  SRGBColorSpace, Vector3, WebGLRenderer,
} from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';

const x = (hour) => (hour - 12) * 2;
const W = 1.1; // lane width

// Sample day. [start hour, end hour]; `drift` blocks stand as tall as they are long.
const LANES = [
  { name: 'Mac', z: -2.6, use: [[8.6, 12.4], [13.2, 18.1], [20.2, 21.4]], drift: [[10.2, 10.55], [15.4, 16.3], [20.5, 21.2]] },
  { name: 'Phone', z: 0, use: [[7.1, 8.3], [12.3, 13.3], [17.2, 19.6], [21.3, 23.2]], drift: [[7.4, 7.8], [18.1, 19.2], [21.7, 22.9]] },
  { name: 'Tablet', z: 2.6, use: [[9.2, 9.8], [14.1, 14.8], [19.4, 22.1]], drift: [[19.8, 20.5]] },
];
// The block the reminder part of the page is about: lunch on the phone.
export const FOCUS = { start: 12.5, end: 13.1, z: 0, height: 3.6 };

const THEMES = {
  light: { rail: '#c9ced8', use: '#7d8595', drift: '#ff8d28', text: '#565d6b', shadow: 0.2, ambient: 2.1, sun: 2.6, slab: '#1c1f26' },
  dark: { rail: '#343945', use: '#8d95a6', drift: '#ff9230', text: '#a3aab8', shadow: 0.55, ambient: 1.1, sun: 2.8, slab: '#e8eaee' },
};

function label(text, size) {
  const c = document.createElement('canvas');
  c.width = 512; c.height = 128;
  const g = c.getContext('2d');
  g.font = '600 76px -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif';
  g.fillStyle = '#fff'; g.textBaseline = 'middle';
  g.fillText(text, 4, 66);
  const map = new CanvasTexture(c); map.colorSpace = SRGBColorSpace; map.anisotropy = 8;
  const m = new Mesh(new PlaneGeometry(size * 4, size), new MeshBasicMaterial({ map, transparent: true, depthWrite: false }));
  m.rotation.x = -Math.PI / 2;
  m.geometry.translate(size * 2, 0, 0); // starts at its position
  return m;
}

export function createScene(canvas) {
  const renderer = new WebGLRenderer({ canvas, antialias: true, alpha: true, powerPreference: 'low-power' });
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = PCFShadowMap;
  const scene = new Scene();
  const camera = new PerspectiveCamera(32, 1, 1, 140);

  const mat = {
    rail: new MeshStandardMaterial({ roughness: 0.9 }),
    use: new MeshStandardMaterial({ roughness: 0.8 }),
    drift: new MeshStandardMaterial({ roughness: 0.55 }),
    slab: new MeshStandardMaterial({ roughness: 0.6, transparent: true }),
    ground: new ShadowMaterial(),
  };
  const labels = [];

  const ground = new Mesh(new PlaneGeometry(160, 80), mat.ground);
  ground.rotation.x = -Math.PI / 2; ground.receiveShadow = true;
  scene.add(ground);

  const box = (w, h, d, m, r) => {
    const g = r ? new RoundedBoxGeometry(w, h, d, 4, Math.min(r, w / 2.01, h / 2.01, d / 2.01)) : new BoxGeometry(w, h, d);
    g.translate(0, h / 2, 0);
    const o = new Mesh(g, m); o.castShadow = o.receiveShadow = true; scene.add(o);
    return o;
  };
  const blocks = [];
  for (const lane of LANES) {
    const rail = box(48, 0.05, W, mat.rail); rail.position.z = lane.z;
    for (const [a, b] of lane.use) { const m = box(x(b) - x(a), 0.16, W, mat.use, 0.07); m.position.set((x(a) + x(b)) / 2, 0.03, lane.z); }
    for (const [a, b] of lane.drift) {
      const m = box(x(b) - x(a), 0.7 + (b - a) * 3, W, mat.drift, 0.14);
      m.position.set((x(a) + x(b)) / 2, 0.05, lane.z); m.scale.y = 0.001; blocks.push(m);
    }
    const t = label(lane.name, 1); t.position.set(24.5, 0.02, lane.z); labels.push(t); scene.add(t);
  }
  for (let h = 6; h <= 23; h++) {
    if (h % 3 && h !== 13) continue;
    const t = label(h === 12 ? 'Noon' : `${h % 12} ${h < 12 ? 'AM' : 'PM'}`, 0.62);
    t.position.set(x(h), 0.01, 4.3); labels.push(t); scene.add(t);
  }

  const focus = box(x(FOCUS.end) - x(FOCUS.start), FOCUS.height, W, mat.drift, 0.14);
  focus.position.set((x(FOCUS.start) + x(FOCUS.end)) / 2, 0.05, FOCUS.z); focus.scale.y = 0.001;
  // The full-screen pause: a slab that lands on top and stops the block growing.
  const slab = box(2.5, 0.3, 2.2, mat.slab, 0.12);
  slab.position.set(focus.position.x, 9, FOCUS.z);

  const sun = new DirectionalLight('#fff', 2.6), ambient = new AmbientLight('#fff', 2);
  sun.castShadow = true;
  sun.shadow.mapSize.set(2048, 2048); sun.shadow.radius = 4; sun.shadow.bias = -0.0008; sun.shadow.normalBias = 0.05;
  Object.assign(sun.shadow.camera, { left: -27, right: 27, top: 18, bottom: -18, near: 1, far: 90 });
  scene.add(sun, sun.target, ambient);

  // Everything the page animates. `sun` is the hour of the day.
  const state = { cx: 6, cy: 15, cz: 27, tx: 1, ty: 0, tz: 0, sun: 8, rise: 0, grow: 0, pause: 0, nudge: 0 };
  const warm = new Color('#ffd9b0'), noon = new Color('#ffffff');
  const target = new Vector3();
  let queued = false, visible = true, portrait = false;

  function draw() {
    queued = false;
    blocks.forEach((b, i) => {
      const t = Math.min(1, Math.max(0, state.rise * 1.9 - (i / blocks.length) * 0.9));
      b.scale.y = Math.max(0.001, 1 - (1 - t) ** 3);
    });
    focus.scale.y = Math.max(0.001, state.grow);
    slab.visible = state.pause > 0.01;
    mat.slab.opacity = Math.min(1, state.pause * 2.5);
    slab.position.y = 0.05 + FOCUS.height * state.grow + (1 - state.pause) * 4;

    // East to west, low at both ends of the day, so shadows sweep like a sundial's.
    const a = ((state.sun - 5) / 16) * Math.PI;
    sun.position.set(-Math.cos(a) * 30, 7 + Math.sin(a) * 24, 11);
    sun.color.copy(warm).lerp(noon, Math.sin(a));

    const k = portrait ? 1.45 : 1;
    const tx = state.tx + (portrait ? state.nudge : 0); // narrow pages need a different centre
    target.set(tx, state.ty, state.tz);
    camera.position.set(tx + (state.cx - state.tx) * k, state.ty + (state.cy - state.ty) * k, state.tz + (state.cz - state.tz) * k);
    camera.lookAt(target);
    renderer.render(scene, camera);
  }
  const invalidate = () => { if (!queued && visible) { queued = true; requestAnimationFrame(draw); } };

  function theme(dark) {
    const t = THEMES[dark ? 'dark' : 'light'];
    for (const k of ['rail', 'use', 'drift', 'slab']) mat[k].color.set(t[k]);
    labels.forEach((l) => l.material.color.set(t.text));
    mat.ground.opacity = t.shadow; ambient.intensity = t.ambient; sun.intensity = t.sun;
    invalidate();
  }
  function resize() {
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (!w || !h) return;
    renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
    renderer.setSize(w, h, false);
    portrait = w < 900;
    camera.aspect = w / h;
    // Keep the subject clear of the words: right of them on wide pages, below them on narrow ones.
    if (portrait) camera.setViewOffset(w, h, 0, -h * 0.2, w, h);
    else camera.setViewOffset(w, h, -w * 0.17, -h * 0.03, w, h);
    camera.updateProjectionMatrix();
    invalidate();
  }
  new ResizeObserver(resize).observe(canvas);
  new IntersectionObserver(([e]) => { visible = e.isIntersecting; invalidate(); }).observe(canvas);
  resize();
  return { state, invalidate, theme };
}
