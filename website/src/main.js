import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';
import { createScene, FOCUS } from './scene.js';

const media = (q, f) => { const m = matchMedia(q); f(m.matches); m.addEventListener('change', (e) => f(e.matches)); };
const root = document.documentElement;

// Put the visitor's own platform first.
const ua = navigator.userAgent;
if (/Android/.test(ua)) root.dataset.os = 'android';

// Links to an answer open it, and so does arriving with one in the address.
function openAnswer() {
  const d = location.hash.length > 1 && document.getElementById(location.hash.slice(1));
  if (d && d.tagName === 'DETAILS') { d.open = true; d.scrollIntoView({ block: 'start' }); }
}
addEventListener('hashchange', openAnswer);
openAnswer();

const x = (h) => (h - 12) * 2, fx = (x(FOCUS.start) + x(FOCUS.end)) / 2;
// Camera and time of day for each part of the story, in page order.
const SHOTS = [
  { cx: 0, cy: 11, cz: 25, tx: 13, ty: 0.8, tz: 0, nudge: 0, sun: 8, grow: 0, pause: 0 },
  { cx: -4, cy: 6, cz: 15, tx: -5.2, ty: 0.6, tz: -1.5, nudge: 0, sun: 10, grow: 0, pause: 0 },
  { cx: fx + 6, cy: 6.5, cz: 15, tx: fx, ty: 1.9, tz: 0, nudge: 0, sun: 13, grow: 1, pause: 1 },
  { cx: 30, cy: 15, cz: 22, tx: 18, ty: 0.4, tz: 0, nudge: 4.5, sun: 18.5, grow: 1, pause: 1 },
];

function start() {
  const canvas = document.querySelector('#tape');
  let s;
  try { s = createScene(canvas); } catch { return; } // No WebGL: the still picture stays.
  root.classList.add('has-3d');
  media('(prefers-color-scheme: dark)', s.theme);
  gsap.registerPlugin(ScrollTrigger);
  const parts = gsap.utils.toArray('.part');
  const marks = gsap.utils.toArray('.marks li');
  const mark = () => marks.forEach((m, i) => m.classList.toggle('on', i === 2 ? s.state.pause > 0.5 : s.state.grow > (i + 1) / 3 - 0.02));
  const changed = () => { mark(); s.invalidate(); };
  Object.assign(s.state, SHOTS[0]);

  gsap.matchMedia().add({ still: '(prefers-reduced-motion: reduce)', moving: '(prefers-reduced-motion: no-preference)' }, (ctx) => {
    if (ctx.conditions.still) {
      // Each part gets its own still view, with no movement in between.
      s.state.rise = 1; changed();
      parts.forEach((p, i) => ScrollTrigger.create({
        trigger: p, start: 'top 50%', end: 'bottom 50%',
        onToggle: (t) => { if (t.isActive) { Object.assign(s.state, SHOTS[i]); changed(); } },
      }));
      return;
    }
    gsap.to(s.state, { rise: 1, duration: 1.5, ease: 'none', onUpdate: changed });
    const tl = gsap.timeline({
      defaults: { ease: 'sine.inOut', duration: 1 }, onUpdate: changed,
      scrollTrigger: { trigger: '.story', start: 'top top', end: 'bottom bottom', scrub: 0.6 },
    });
    const { grow: _g, pause: _p, ...lunch } = SHOTS[2];
    const { grow: _g2, pause: _p2, ...work } = SHOTS[1];
    const { grow: _g3, pause: _p3, ...night } = SHOTS[3];
    // One unit per screen of scrolling. The reminder part is two screens long.
    tl.to(s.state, work, 0)
      .to(s.state, lunch, 1)
      .to(s.state, { grow: 1, ease: 'none', duration: 0.7 }, 2)
      .to(s.state, { pause: 1, ease: 'power2.in', duration: 0.25 }, 2.65)
      .to(s.state, night, 3);
  });
}
start();
