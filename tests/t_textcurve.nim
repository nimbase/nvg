## Text on a path: placement, offsets, anchors, capture.
import std/math
import std/unittest
import nvg
import ./fontbuilder

proc hGuide(x0, y, x1: float64): Path =
  result = Path()
  result.moveTo(x0, y, identity())
  result.lineTo(x1, y, identity())

proc close(a, b: float64, eps = 0.05): bool = abs(a - b) < eps

proc countInk(c: Canvas): int =
  for px in c.surf.pixels:
    if px != 255u8:
      inc result

test "straight guide matches straight text":
  let font = loadFontBytes(buildTestFont())
  var a = newCanvas(160, 60)
  a.clear(rgb(255, 255, 255))
  a.setFillColor(rgbf(0, 0, 0))
  let advA = a.fillText(font, 20.0, 10, 30, "AB")
  var b = newCanvas(160, 60)
  b.clear(rgb(255, 255, 255))
  b.setFillColor(rgbf(0, 0, 0))
  let advB = b.fillTextOnPath(font, 20.0, hGuide(10, 30, 150), "AB")
  check advA == advB
  var maxDiff = 0
  for i in 0 ..< a.surf.pixels.len:
    let d = abs(int(b.surf.pixels[i]) - int(a.surf.pixels[i]))
    if d > maxDiff:
      maxDiff = d
  check maxDiff <= 1

test "guide rotation turns the bounds":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(160, 160)
  let straight = c.textBounds(font, 20.0, 0, 0, "AB")
  var g = Path()
  g.moveTo(30, 10, identity())
  g.lineTo(30, 150, identity())
  let b = c.textOnPathBounds(font, 20.0, g, "AB")
  check b.w < b.h
  check close(b.w, straight.h) and close(b.h, 20.0)

test "path offsets stack one em":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(160, 90)
  let g = hGuide(10, 30, 150)
  let bd = c.textOnPathBounds(font, 20.0, g, "AB", tpaStart,
    tpaDescender)
  let ba = c.textOnPathBounds(font, 20.0, g, "AB", tpaStart,
    tpaAscender)
  let bc = c.textOnPathBounds(font, 20.0, g, "AB", tpaStart,
    tpaCenter)
  check close(ba.y - bd.y, 20.0)
  check bc.y > bd.y and bc.y < ba.y
  check close(bd.h, ba.h) and close(bd.h, bc.h)

test "path anchors spread the advance":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(160, 60)
  let g = hGuide(10, 30, 110)
  let s = c.textOnPathBounds(font, 20.0, g, "AB", tpaStart)
  let m = c.textOnPathBounds(font, 20.0, g, "AB", tpaMiddle)
  let e = c.textOnPathBounds(font, 20.0, g, "AB", tpaEnd)
  check close(s.x, 10.0) and close(e.x, 84.0)
  # Ink (not the advance) defines the edges: B ink ends at pen 20.
  check close(e.x + e.w, 104.0)
  check close(m.x, 10.0 + (100.0 - 26.0) * 0.5)

test "newlines and empty guides draw nothing":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(80, 40)
  c.clear(rgb(255, 255, 255))
  c.setFillColor(rgbf(0, 0, 0))
  check c.fillTextOnPath(font, 20.0, hGuide(10, 20, 70), "A\nB") == 0.0
  check c.fillTextOnPath(font, 20.0, Path(), "AB") == 0.0
  check countInk(c) == 0

test "short guides overflow along the end tangent":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(160, 60)
  c.clear(rgb(255, 255, 255))
  c.setFillColor(rgbf(0, 0, 0))
  check c.fillTextOnPath(font, 20.0, hGuide(10, 30, 20), "AB") == 26.0
  let pastEnd = c.surface.getPixel(25, 25)
  check pastEnd.r < 0.1 and pastEnd.g < 0.1 and pastEnd.b < 0.1

test "spans keep colors on paths":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(160, 60)
  c.clear(rgb(255, 255, 255))
  c.setFillColor(rgbf(0, 0, 0))
  let spans = [TextSpan(first: 1, last: 2, hasColor: true,
    color: rgbf(1, 0, 0))]
  discard c.fillSpansOnPath(font, 20.0, hGuide(10, 30, 150), "AB",
    spans)
  let red = c.surface.getPixel(29, 25)
  check red.r > 0.9 and red.g < 0.1 and red.b < 0.1

test "outlines capture on-path groups and bounds":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(160, 60)
  let o = c.textOnPathOutlines(font, 20.0, hGuide(10, 30, 150), "AB")
  check o.groups.len == 1 and not o.groups[0].hasColor
  check o.advance == 26.0
  check o.bounds.w > 0.0 and o.bounds.h > 0.0
  let spans = [TextSpan(first: 1, last: 2, hasColor: true,
    color: rgbf(1, 0, 0))]
  let so = c.spansOnPathOutlines(font, 20.0, hGuide(10, 30, 150),
    "AB", spans)
  check so.groups.len == 2
  check so.groups[1].hasColor and
    sameColor(so.groups[1].color, rgbf(1, 0, 0))

test "scaleToFit squeezes the advance onto the guide":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(160, 60)
  c.setFillColor(rgbf(0, 0, 0))
  let b = c.textOnPathBounds(font, 20.0, hGuide(10, 30, 20), "AB",
    tpaStart, tpaBaseline, true)
  check close(b.x, 10.0)
  # Spacing scales, bodies keep size: B ink ends at pen 12k + 8.
  check close(b.w, 12.0 * 10.0 / 26.0 + 8.0)
  check c.fillTextOnPath(font, 20.0, hGuide(10, 30, 20), "AB",
    tpaStart, tpaBaseline, true) == 26.0

test "arch guides bend the text":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(160, 120)
  c.clear(rgb(255, 255, 255))
  c.setFillColor(rgbf(0, 0, 0))
  var g = Path()
  g.arc(80, 90, 40, 180.0, 360.0, wCCW, identity())
  let b = c.textOnPathBounds(font, 20.0, g, "AB", tpaMiddle)
  check b.w > 0.0 and b.h > 0.0
  discard c.fillTextOnPath(font, 20.0, g, "AB", tpaMiddle)
  check countInk(c) > 100
  let straight = hGuide(10, 30, 150)
  let bs = c.textOnPathBounds(font, 20.0, straight, "AB", tpaMiddle)
  check abs(b.y - bs.y) > 5.0
