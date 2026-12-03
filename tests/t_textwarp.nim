## Envelope text warps: identity, shapes, paint, boxes.
import std/unittest
import nvg
import ./fontbuilder

proc close(a, b: float64, eps = 0.05): bool = abs(a - b) < eps

proc countInk(c: Canvas): int =
  for px in c.surf.pixels:
    if px != 255u8:
      inc result

test "zero knobs are bit-identical for every kind":
  var c = newCanvas(200, 80)
  let o = c.textOutlines(loadFontBytes(buildTestFont()), 20.0, 10, 30,
    "AB")
  let refSvg = pathSvgData(o.path)
  for k in TextWarpKind:
    let w = warpedOutlines(o, TextWarpOpts(kind: k))
    check pathSvgData(w.path) == refSvg
    check w.bounds == o.bounds
    check w.advance == o.advance

test "arc sags the middle down":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(200, 80)
  let adv = c.fillWarpedText(font, 20.0, 10, 50, "AB",
    TextWarpOpts(kind: twArc, bend: 0.5))
  check adv == 26.0
  let wo = c.warpedTextOutlines(font, 20.0, 10, 50, "AB",
    TextWarpOpts(kind: twArc, bend: 0.5))
  let so = c.textOutlines(font, 20.0, 10, 50, "AB")
  check wo.bounds.y > so.bounds.y
  check wo.bounds.h > so.bounds.h
  check countInk(c) > 100

test "every kind paints ink":
  let font = loadFontBytes(buildTestFont())
  for k in TextWarpKind:
    var c = newCanvas(200, 120)
    c.clear(rgb(255, 255, 255))
    c.setFillColor(rgbf(0, 0, 0))
    check c.fillWarpedText(font, 20.0, 10, 60, "AB",
      TextWarpOpts(kind: k, bend: 0.5)) == 26.0
    let wo = c.warpedTextOutlines(font, 20.0, 10, 60, "AB",
      TextWarpOpts(kind: k, bend: 0.5))
    check wo.bounds.w > 0.0 and wo.bounds.h > 0.0
    check countInk(c) > 100

test "orientation swaps the long axis":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(200, 120)
  let h = c.warpedTextOutlines(font, 20.0, 10, 60, "AB",
    TextWarpOpts(kind: twArc, bend: 0.5))
  let v = c.warpedTextOutlines(font, 20.0, 10, 60, "AB",
    TextWarpOpts(kind: twArc, bend: 0.5, orientation: twoVertical))
  check h.bounds != v.bounds
  check v.bounds.w > 0.0 and v.bounds.h > 0.0

test "secondary knobs shear and scale":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(260, 120)
  let so = c.textOutlines(font, 20.0, 10, 60, "AB")
  # Isolated shear (bend 0): rows lean by slant angle, independent
  # of text length (aspect-corrected to a +-3.5px shift here).
  let sh = c.warpedTextOutlines(font, 20.0, 10, 60, "AB",
    TextWarpOpts(kind: twWave, bend: 0.0, horizontal: 0.5))
  check close(sh.bounds.x, 11.5)
  check close(sh.bounds.w, 22.0)
  check sh.bounds.w > so.bounds.w
  let sc = c.warpedTextOutlines(font, 20.0, 10, 60, "AB",
    TextWarpOpts(kind: twArc, bend: 0.5, vertical: 0.5))
  check close(sc.bounds.h, 1.5 * 17.0)

test "spans keep colors through warp":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(200, 120)
  c.clear(rgb(255, 255, 255))
  c.setFillColor(rgbf(0, 0, 0))
  let spans = [TextSpan(first: 1, last: 2, hasColor: true,
    color: rgbf(1, 0, 0))]
  discard c.fillWarpedSpans(font, 20.0, 10, 60, "AB", spans,
    TextWarpOpts(kind: twWave, bend: 0.5))
  let red = c.surface.getPixel(29, 50)
  check red.r > 0.9 and red.g < 0.1 and red.b < 0.1
  let black = c.surface.getPixel(15, 52)
  check black.r < 0.1 and black.g < 0.1 and black.b < 0.1
  let so = c.warpedSpansOutlines(font, 20.0, 10, 60, "AB", spans,
    TextWarpOpts(kind: twWave, bend: 0.5))
  check so.groups.len == 2
  check so.groups[1].hasColor and
    sameColor(so.groups[1].color, rgbf(1, 0, 0))

test "image boxes are skipped without crashing":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(200, 120)
  let id = c.createImageRGBA(8, 8, {}, newSeq[uint8](8 * 8 * 4))
  check id != 0
  let spans = [TextSpan(first: 1, last: 4, box: SpanBox(kind: sbkImage,
    imageId: id, imageW: 8.0, imageH: 8.0))]
  c.clear(rgb(255, 255, 255))
  c.setFillColor(rgbf(0, 0, 0))
  let o = TextBoxOpts(maxW: 200.0)
  discard c.fillWarpedSpanBox(font, 20.0, 10, 60, "A\xEF\xBF\xBC",
    spans, o, TextWarpOpts(kind: twBulge, bend: 0.5))
  check countInk(c) > 0

test "stroke warp draws ink":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(200, 120)
  c.clear(rgb(255, 255, 255))
  c.setStrokeColor(rgbf(0, 0, 0))
  c.setStrokeWidth(1.5)
  discard c.strokeWarpedText(font, 20.0, 10, 60, "AB",
    TextWarpOpts(kind: twRise, bend: 0.5))
  check countInk(c) > 0

test "box warps paint and capture":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(200, 120)
  c.clear(rgb(255, 255, 255))
  c.setFillColor(rgbf(0, 0, 0))
  let o = TextBoxOpts(maxW: 120.0)
  check c.fillWarpedTextBox(font, 20.0, 10, 20, "AB", o,
    TextWarpOpts(kind: twArch, bend: 0.4)) == 26.0
  let bo = c.warpedTextBoxOutlines(font, 20.0, 10, 20, "AB", o,
    TextWarpOpts(kind: twArch, bend: 0.4))
  check bo.bounds.h > 0.0 and bo.bounds.w > 0.0
  check countInk(c) > 0
  let spans = [TextSpan(first: 0, last: 1, hasColor: true,
    color: rgbf(1, 0, 0))]
  let so = c.warpedSpanBoxOutlines(font, 20.0, 10, 60, "AB", spans,
    o, TextWarpOpts(kind: twBulge, bend: 0.4))
  check so.groups.len == 2
  check so.groups[1].hasColor
