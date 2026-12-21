.pragma library

// Geometry of a flat paper fold at the top-right corner of a W×H screen.
//
// The corner C = (W, 0) is pulled to the point P. The crease is the
// perpendicular bisector of CP: the part of the page on C's side of it
// (the gap) is lifted, and its reflection across the crease (the flap)
// lands on P's side, with its free corner exactly at P.

var BIG = 20000

function fold(W, H, px, py) {
  var cx = W, cy = 0
  var vx = px - cx, vy = py - cy
  var d = Math.sqrt(vx * vx + vy * vy)
  if (d < 0.5) return { d: 0, empty: true }
  var ux = vx / d, uy = vy / d
  var mx = (cx + px) / 2, my = (cy + py) / 2
  return {
    d: d, empty: false,
    ux: ux, uy: uy,      // from C towards P
    nx: -uy, ny: ux,     // along the crease
    mx: mx, my: my,      // midpoint of CP, on the crease
    angle: Math.atan2(uy, ux),
    W: W, H: H
  }
}

// Signed distance from the crease: negative on C's side.
function side(f, x, y) {
  return (x - f.mx) * f.ux + (y - f.my) * f.uy
}

function affine(a, b, c, d, tx, ty) {
  // Maps (x, y) to (a x + c y + tx, b x + d y + ty).
  return Qt.matrix4x4(a, c, 0, tx, b, d, 0, ty, 0, 0, 1, 0, 0, 0, 0, 1)
}

// An item of size BIG × 2·BIG whose local rect covers the half-plane on P's
// side (towards = 1) or on C's side (towards = -1).
function halfPlane(f, towards) {
  var ux = f.ux * towards, uy = f.uy * towards
  var cos = ux, sin = uy
  return affine(cos, sin, -sin, cos, f.mx + BIG * sin, f.my - BIG * cos)
}

// The inverse of halfPlane: lets the children of a half-plane clip use screen
// coordinates again.
function halfPlaneInverse(f, towards) {
  var ux = f.ux * towards, uy = f.uy * towards
  var cos = ux, sin = uy
  return affine(cos, -sin, sin, cos,
    -(cos * f.mx + sin * f.my),
    -(-sin * f.mx + cos * f.my) + BIG)
}

// Reflection across the crease.
function reflection(f) {
  var ux = f.ux, uy = f.uy
  var k = 2 * (f.mx * ux + f.my * uy)
  return affine(1 - 2 * ux * ux, -2 * ux * uy, -2 * ux * uy, 1 - 2 * uy * uy, k * ux, k * uy)
}

// An item whose local x runs away from the crease into C's side and whose
// local y runs along the crease (centered at y = BIG).
function creaseFrame(f) {
  return affine(-f.ux, -f.uy, f.nx, f.ny, f.mx - BIG * f.nx, f.my - BIG * f.ny)
}

// The 1 px edge along the crease: local x along it (centered at BIG), height 1.
function creaseLine(f, thickness) {
  var t = thickness || 1
  return affine(f.nx, f.ny, f.ux, f.uy,
    f.mx - BIG * f.nx - f.ux * t / 2, f.my - BIG * f.ny - f.uy * t / 2)
}

function reflectPoint(f, x, y) {
  var s = side(f, x, y)
  return { x: x - 2 * s * f.ux, y: y - 2 * s * f.uy }
}

// The screen rectangle clipped to C's side of the crease.
function gapPolygon(f) {
  if (f.empty) return []
  var pts = [{ x: 0, y: 0 }, { x: f.W, y: 0 }, { x: f.W, y: f.H }, { x: 0, y: f.H }]
  var result = []
  for (var i = 0; i < pts.length; i++) {
    var a = pts[i], b = pts[(i + 1) % pts.length]
    var sa = side(f, a.x, a.y), sb = side(f, b.x, b.y)
    if (sa <= 0) result.push(a)
    if ((sa < 0 && sb > 0) || (sa > 0 && sb < 0)) {
      var tt = sa / (sa - sb)
      result.push({ x: a.x + (b.x - a.x) * tt, y: a.y + (b.y - a.y) * tt })
    }
  }
  return result
}

function flapPolygon(f) {
  var gap = gapPolygon(f)
  var out = []
  for (var i = 0; i < gap.length; i++) out.push(reflectPoint(f, gap[i].x, gap[i].y))
  return out
}

function inPolygon(poly, x, y) {
  var inside = false
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    var a = poly[i], b = poly[j]
    if (((a.y > y) !== (b.y > y)) && (x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x)) inside = !inside
  }
  return inside
}

function inGap(f, x, y) {
  return !f.empty && x >= 0 && y >= 0 && x <= f.W && y <= f.H && side(f, x, y) < 0
}

function inFlap(f, x, y) {
  if (f.empty || side(f, x, y) < 0) return false
  var r = reflectPoint(f, x, y)
  return r.x >= 0 && r.y >= 0 && r.x <= f.W && r.y <= f.H
}

// Whether a rectangle lies entirely in the gap, with a margin from the crease.
function rectInGap(f, x, y, w, h, margin) {
  if (f.empty) return false
  var m = margin || 0
  var corners = [[x, y], [x + w, y], [x, y + h], [x + w, y + h]]
  for (var i = 0; i < 4; i++) {
    if (side(f, corners[i][0], corners[i][1]) > -m) return false
  }
  return true
}

// x-extent of a convex polygon within the band y0..y1.
function bandExtent(poly, y0, y1) {
  var minX = Infinity, maxX = -Infinity
  for (var i = 0; i < poly.length; i++) {
    var a = poly[i], b = poly[(i + 1) % poly.length]
    var lo = Math.max(y0, Math.min(a.y, b.y)), hi = Math.min(y1, Math.max(a.y, b.y))
    if (lo > hi) continue
    var ys = a.y === b.y ? [a.y] : [lo, hi]
    for (var k = 0; k < ys.length; k++) {
      var x = a.y === b.y ? null : a.x + (b.x - a.x) * (ys[k] - a.y) / (b.y - a.y)
      var xs = x === null ? [a.x, b.x] : [x]
      for (var q = 0; q < xs.length; q++) { minX = Math.min(minX, xs[q]); maxX = Math.max(maxX, xs[q]) }
    }
  }
  return minX <= maxX ? { x0: minX, x1: maxX } : null
}

// The gap and the flap as `count` horizontal strips, for the input mask: a
// layer surface takes rectangles, and a staircase keeps clicks next to the
// fold going to the windows below.
function strips(f, count) {
  var out = []
  for (var i = 0; i < count; i++) out.push({ x: 0, y: 0, w: 0, h: 0 })
  if (f.empty) return out
  var polys = [gapPolygon(f), flapPolygon(f)]
  var minY = Infinity, maxY = -Infinity
  for (var p = 0; p < polys.length; p++)
    for (var i2 = 0; i2 < polys[p].length; i2++) {
      minY = Math.min(minY, polys[p][i2].y); maxY = Math.max(maxY, polys[p][i2].y)
    }
  minY = Math.max(0, minY); maxY = Math.min(f.H, maxY)
  if (maxY <= minY) return out
  var step = (maxY - minY) / count
  for (var s = 0; s < count; s++) {
    var y0 = minY + s * step, y1 = y0 + step
    var x0 = Infinity, x1 = -Infinity
    for (var p2 = 0; p2 < polys.length; p2++) {
      var e = bandExtent(polys[p2], y0, y1)
      if (e) { x0 = Math.min(x0, e.x0); x1 = Math.max(x1, e.x1) }
    }
    if (x0 > x1) continue
    x0 = Math.max(0, Math.floor(x0)); x1 = Math.min(f.W, Math.ceil(x1))
    out[s] = { x: x0, y: Math.floor(y0), w: Math.max(0, x1 - x0), h: Math.ceil(y1) - Math.floor(y0) }
  }
  return out
}

// The three corners of the gap triangle's interior, used to place the
// password card: its centroid.
function gapCentroid(f) {
  var poly = gapPolygon(f)
  var x = 0, y = 0
  for (var i = 0; i < poly.length; i++) { x += poly[i].x; y += poly[i].y }
  return poly.length ? { x: x / poly.length, y: y / poly.length } : { x: f.W, y: 0 }
}

// Where P rests when the page is fully unfolded: the crease crosses near the
// bottom-left corner, leaving a small corner of the flap there to grab.
function fullOpenPoint(W, H, keep) {
  var dx = -W, dy = H
  var diag = Math.sqrt(dx * dx + dy * dy)
  var t = 2 * (diag - keep)
  return { x: W + dx / diag * t, y: dy / diag * t }
}

// Scales the pull so it stops at distance maxD from the corner.
function clampPull(W, px, py, maxD) {
  var vx = px - W, vy = py
  var d = Math.sqrt(vx * vx + vy * vy)
  if (d <= maxD || d === 0) return { x: px, y: py }
  return { x: W + vx / d * maxD, y: vy / d * maxD }
}

// Where to put a card of w × h so it sits whole in the gap: around its
// middle, moved towards the corner as far as it takes; right by the corner if
// it fits nowhere.
function cardSpot(f, w, h, margin) {
  if (!f || f.empty) return { x: 0, y: 0 }
  var c = gapCentroid(f)
  var cornerX = f.W - w - margin, cornerY = margin
  var x = Math.max(margin, Math.min(c.x - w / 2, cornerX))
  var y = Math.max(margin, Math.min(c.y - h / 2, f.H - h - margin))
  for (var i = 0; i <= 20; i++) {
    var k = i / 20
    var at = { x: x + (cornerX - x) * k, y: y + (cornerY - y) * k }
    if (rectInGap(f, at.x, at.y, w, h, margin / 3)) return at
  }
  // Too tight for the margin: right up against the corner.
  return { x: f.W - w - margin / 3, y: margin / 3 }
}
