// node tests/geometry.test.mjs — checks the fold geometry without Qt.
import fs from "node:fs"
import assert from "node:assert/strict"

const src = fs.readFileSync(new URL("../Geometry.js", import.meta.url), "utf8").replace(".pragma library", "")
const Qt = { matrix4x4: (...m) => m }
const G = new Function("Qt", src + "; return { fold, side, halfPlane, halfPlaneInverse, reflection, creaseFrame, creaseLine, gapPolygon, flapPolygon, inGap, inFlap, strips, fullOpenPoint, clampPull, rectInGap, cardSpot, BIG }")(Qt)

const apply = (m, x, y) => ({ x: m[0] * x + m[1] * y + m[3], y: m[4] * x + m[5] * y + m[7] })
const close = (a, b, msg) => { assert.ok(Math.abs(a.x - b.x) < 1e-6 && Math.abs(a.y - b.y) < 1e-6, msg + ` ${JSON.stringify(a)} vs ${JSON.stringify(b)}`) }

const W = 1920, H = 1080
for (const [px, py] of [[1400, 300], [1900, 900], [200, 50], [1000, 1000]]) {
  const f = G.fold(W, H, px, py)
  close(apply(G.reflection(f), W, 0), { x: px, y: py }, "reflection sends C to P")
  for (const tw of [1, -1]) {
    const m = G.halfPlane(f, tw), inv = G.halfPlaneInverse(f, tw)
    for (const [x, y] of [[10, 20], [300, 700], [1919, 3]]) {
      const l = apply(inv, x, y)
      close(apply(m, l.x, l.y), { x, y }, "halfPlane ∘ inverse = id")
      const inside = l.x >= 0 && l.x <= G.BIG && l.y >= 0 && l.y <= 2 * G.BIG
      assert.equal(inside, G.side(f, x, y) * tw >= 0, "half-plane rect covers the right side")
    }
  }
  // crease frame: local x>0 is C's side
  const cf = apply(G.creaseFrame(f), 5, G.BIG)
  assert.ok(G.side(f, cf.x, cf.y) < 0 && Math.abs(G.side(f, cf.x, cf.y) + 5) < 1e-6)
  const cl = apply(G.creaseLine(f, 1), G.BIG, 0.5)
  close(cl, { x: f.mx, y: f.my }, "crease line centered on M")
  assert.ok(G.inGap(f, W - 1, 1), "corner pixel is in the gap")
  assert.ok(G.inFlap(f, px - (px - W) * 0.02, py * 0.98), "near P is in the flap")
  const st = G.strips(f, 16)
  assert.equal(st.length, 16)
  assert.ok(st.some(s => s.w > 0))
}
const fo = G.fullOpenPoint(W, H, 90)
const f = G.fold(W, H, fo.x, fo.y)
assert.ok(G.side(f, 0, H) > 0 && G.side(f, 0, H) < 100, "a small corner is left at the bottom left")
assert.ok(G.inGap(f, 10, 10) && G.inGap(f, W - 10, H - 10))
const c = G.clampPull(W, 0, 1000, 500)
assert.ok(Math.abs(Math.hypot(c.x - W, c.y) - 500) < 1e-6)
// The password card sits whole in the gap where a locked page stops, on any screen.
for (const [w, h] of [[1280, 720], [1366, 768], [1920, 1080], [2560, 1440]]) {
  const stop = Math.hypot(w, h) * 0.5
  for (const deg of [35, 45, 60]) {
    const a = deg * Math.PI / 180
    const g = G.fold(w, h, w - Math.cos(a) * stop, Math.sin(a) * stop)
    const at = G.cardSpot(g, 312, 78, 24)
    assert.ok(G.rectInGap(g, at.x, at.y, 312, 78, 0), `card in the gap at ${w}x${h}, ${deg}°`)
  }
}
console.log("geometry ok")
