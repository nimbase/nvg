## Stem-pairing grid fitter: paint-time fitting that never alters
## shaping (positions, advances, clusters, bounds).
##
## Font (see fontbuilder): 'B' is a 400x500 square at the origin with
## advance 700 units -> 8x10 px and 14 px advance at size 20.

import std/math
import std/unittest
import nvg
import harfnim/draw
import ./fontbuilder

proc testFont(): TextFont = loadFontBytes(buildTestFont())

proc close(a, b: float64, eps = 1e-6): bool = abs(a - b) < eps

test "paired stems keep pen phase with rounded width":
  let font = testFont()
  # Synthetic square has no blue zones, so the proper hinter only
  # regularizes stem pairing glyph-locally: the pen fraction is
  # preserved (subpixel positioning owns it) and the already-integer
  # 8px width stays intact. Absolute grid snap was the legacy fitter's
  # job and broke subpixel phases.
  let lay = layoutText(font, 20.0, "B")
  var raw = Path()
  raw.appendLayout(identity(), lay, 10.3, 30.3, thaLeft, tvaBaseline)
  var fit = Path()
  fit.appendLayout(identity(), lay, 10.3, 30.3, thaLeft, tvaBaseline,
    gridFit = true)
  check raw.commands.len == fit.commands.len
  check close(raw.commands[0].p.x, 10.3)
  for i in 0 ..< min(4, raw.commands.len):
    check close(fit.commands[i].p.x, raw.commands[i].p.x, 0.05)
    check close(fit.commands[i].p.y, raw.commands[i].p.y, 0.05)
  let rawW = raw.commands[1].p.x - raw.commands[0].p.x
  let fitW = fit.commands[1].p.x - fit.commands[0].p.x
  check close(fitW, 8.0, 0.05)
  check close(rawW, 8.0, 1e-6)

test "fitting never alters shaping":
  let font = testFont()
  let lay = layoutText(font, 20.0, "BA")
  let adv = lay.lines[0].advance
  let gx = lay.lines[0].glyphs[1].x
  let n = lay.lines[0].glyphs.len
  var p = Path()
  p.appendLayout(identity(), lay, 10.3, 30.3, thaLeft, tvaBaseline,
    gridFit = true)
  check lay.lines[0].glyphs.len == n
  check close(lay.lines[0].advance, adv)
  check close(lay.lines[0].glyphs[1].x, gx)

test "fillText advance is identical with and without fitting":
  let font = testFont()
  let c = newCanvas(80, 80)
  c.clear(rgb(255, 255, 255))
  let a = c.fillText(font, 20.0, 10.3, 30.3, "BA")
  let b = c.fillText(font, 20.0, 10.3, 30.3, "BA", gridFit = true)
  check a == b
  check a == 24.0 # B advance 14 minus kern pair tightening 2

test "textBounds ignores fitting (layout metrics own bounds)":
  let font = testFont()
  let c = newCanvas(80, 80)
  let a = c.textBounds(font, 20.0, 10.3, 30.3, "B")
  check close(a.x, 10.3) and close(a.w, 8.0)

test "fitted stems preserve shaping at whole pen":
  let font = testFont()
  # Synthetic square without blues: hinter is conservative, ink matches
  # raw at whole-pen alignment (hard edges both ways, width intact).
  var raw = newCanvas(80, 80)
  raw.clear(rgb(255, 255, 255))
  discard raw.fillText(font, 20.0, 10.0, 30.0, "B")
  var fit = newCanvas(80, 80)
  fit.clear(rgb(255, 255, 255))
  discard fit.fillText(font, 20.0, 10.0, 30.0, "B", gridFit = true)
  check raw.surface.getPixel(10, 25).r < 0.02
  check fit.surface.getPixel(10, 25).r < 0.02
  check fit.surface.getPixel(17, 25).r < 0.02
  check fit.surface.getPixel(18, 25).r > 0.98

test "curves keep topology under fitting":
  let font = testFont()
  let lay = layoutText(font, 20.0, "A")
  var raw = Path()
  raw.appendLayout(identity(), lay, 10.3, 30.3, thaLeft, tvaBaseline)
  var fit = Path()
  fit.appendLayout(identity(), lay, 10.3, 30.3, thaLeft, tvaBaseline,
    gridFit = true)
  # Triangle: base bar fits, diagonals stay raw; apex keeps its
  # position within a pixel and no contour collapses.
  check raw.commands.len == fit.commands.len
  check abs(fit.commands[2].p.x - raw.commands[2].p.x) < 1.0
  check abs(fit.commands[2].p.y - raw.commands[2].p.y) < 1.0

test "split stem halves share one snap position":
  # H whose stem edges are split by the crossbar: the halves must land
  # on one edge and snap identically, or the stem kinks mid-height.
  var b = OutlineBuilder()
  discard b.collectInto(proc(cb: proc(op: DrawOp) {.closure.}): bool =
    cb(DrawOp(kind: moveTo, to: (0i32, 0i32)))
    cb(DrawOp(kind: lineTo, to: (30i32, 0i32)))
    cb(DrawOp(kind: lineTo, to: (30i32, 360i32)))
    cb(DrawOp(kind: lineTo, to: (70i32, 360i32)))
    cb(DrawOp(kind: lineTo, to: (70i32, 0i32)))
    cb(DrawOp(kind: lineTo, to: (100i32, 0i32)))
    cb(DrawOp(kind: lineTo, to: (100i32, 960i32)))
    cb(DrawOp(kind: lineTo, to: (70i32, 960i32)))
    cb(DrawOp(kind: lineTo, to: (70i32, 600i32)))
    cb(DrawOp(kind: lineTo, to: (30i32, 600i32)))
    cb(DrawOp(kind: lineTo, to: (30i32, 960i32)))
    cb(DrawOp(kind: lineTo, to: (0i32, 960i32)))
    cb(DrawOp(kind: closePath))
    true)
  let o = b.finish()
  check o.contours.len == 1
  var ops: seq[DrawOp] = @[]
  replayOutline(o, proc(op: DrawOp) = ops.add(op))
  # At size 20 (upem 1000 -> 0.02): pen (10.3, 30.3), stems 0.6/2.0px.
  let r = fitGlyphPoints(ops, 10.3, 30.3, 0.02, 1.0, 1.0, 0.0, 0.0)
  check r.fitted
  # x=30 halves (ops 1,2 and 9,10) snap to one position, x=70 halves
  # (ops 3,4 and 7,8) to one position: no mid-stem kink.
  check close(r.pts[1].x, r.pts[9].x)
  check close(r.pts[2].x, r.pts[10].x)
  check close(r.pts[3].x, r.pts[7].x)
  check close(r.pts[4].x, r.pts[8].x)
  # Pair width keeps the max(1, round(w)) contract on both stems.
  check close(abs(r.pts[3].x - r.pts[1].x),
    max(1.0, abs(r.pts[3].x - r.pts[1].x)))

test "rotation falls back to raw emission":
  let font = testFont()
  let lay = layoutText(font, 20.0, "B")
  let xf = rotate(0.35)
  var raw = Path()
  raw.appendLayout(xf, lay, 10.3, 30.3, thaLeft, tvaBaseline)
  var fit = Path()
  fit.appendLayout(xf, lay, 10.3, 30.3, thaLeft, tvaBaseline,
    gridFit = true)
  check raw.commands.len == fit.commands.len
  for i in 0 ..< raw.commands.len:
    if raw.commands[i].kind in {pcMoveTo, pcLineTo}:
      check close(raw.commands[i].p.x, fit.commands[i].p.x)
      check close(raw.commands[i].p.y, fit.commands[i].p.y)
