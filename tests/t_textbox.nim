## Text box tests on the synthetic font (see fontbuilder).
## Size 20: A = 12 advance / 10 ink, B = 14 / 8, space = 10 (no ink),
## A ink y -14..0, B ink y -10..0. All expectations hand-computed.

import std/unittest
import harfnim
import nvg
import ./fontbuilder

proc testCanvas(): Canvas =
  let c = newCanvas(120, 120)
  c.clear(rgb(255, 255, 255))
  discard c.createFontMem("t", buildTestFont())
  c.setFontFace("t")
  c.setFontSize(20.0)
  c.setFillColor(rgbf(0, 0, 0))
  c

proc close(a, b: float64, eps = 0.05): bool = abs(a - b) < eps

test "wrap splits on words, widest advance wins":
  let c = testCanvas()
  let m = c.measureTextBox(0, 0, 20, 200, "A B")
  check m.lineCount == 2
  check m.advance == 14.0
  let flat = c.measureTextBox(0, 0, 20, 200, "A B", wrap = false)
  check flat.lineCount == 1
  check flat.advance == 36.0

test "justify spreads sole and non-last lines to the box":
  let font = loadFontBytes(buildTestFont())
  let bl = layoutBox(font, 20.0, "A B", 0.0, 1.2, 0.0, 46.0, 0.0,
    thaJustify, tvaTop, false, toVisible, tfNone, 1.0, [])
  check bl.lay.lines.len == 1
  check bl.lay.lines[0].advance == 46.0
  check bl.lay.lines[0].glyphs.len == 3 # chunks keep the space glyph
  check close(bl.lay.lines[0].glyphs[2].x, 32.0) # B after 12 + gap 20
  check bl.lay.lines[0].glyphs[2].cluster == 2u32
  let ml = layoutBox(font, 20.0, "A B C\nA", 0.0, 1.2, 0.0, 46.0,
    0.0, thaJustify, tvaTop, true, toVisible, tfNone, 1.0, [])
  check ml.lay.lines.len == 3
  check ml.lay.lines[0].advance == 46.0 # wrapped, not last
  check ml.lay.lines[1].advance == 10.0 # last of para follows ha
  check ml.lay.lines[2].advance == 12.0 # sole single word: plain

test "ellipsis trims to the box":
  let font = loadFontBytes(buildTestFont())
  let bl = layoutBox(font, 20.0, "AB", 0.0, 1.2, 0.0, 20.0, 0.0,
    thaLeft, tvaTop, false, toEllipsis, tfNone, 1.0, [])
  check bl.lay.lines[0].advance == 10.0 # "A…" (22) -> "…" (10)
  check bl.lay.lines[0].glyphs.len == 1
  let fits = layoutBox(font, 20.0, "A", 0.0, 1.2, 0.0, 20.0, 0.0,
    thaLeft, tvaTop, false, toEllipsis, tfNone, 1.0, [])
  check fits.lay.lines[0].advance == 12.0

test "box vertical align anchors ink in the box":
  let c = testCanvas()
  let t = c.textBoxBounds(0, 100, 200, 28, "A", thaLeft, tvaTop)
  check close(t.y, 100.0) and close(t.h, 14.0)
  let m = c.textBoxBounds(0, 100, 200, 28, "A", thaLeft, tvaMiddle)
  check close(m.y, 107.0) and close(m.h, 14.0)
  let b = c.textBoxBounds(0, 100, 200, 28, "A", thaLeft, tvaBottom)
  check close(b.y, 114.0) and close(b.h, 14.0)

test "shrink fits whole pixels, stretch fills":
  let c = testCanvas()
  let sh = c.measureTextBox(0, 0, 20, 200, "AB", fit = tfShrink)
  check sh.sizePx == 15.0 # 16 -> 20.8 wide, 15 -> 19.5 wide
  check sh.advance == 19.5
  let noop = c.measureTextBox(0, 0, 20, 200, "A", fit = tfShrink)
  check noop.sizePx == 20.0
  let st = c.measureTextBox(0, 0, 20, 200, "A", fit = tfStretch)
  check st.sizePx == 33.0 # 0.6 px/px: 33 -> 19.8, 34 -> 20.4
  check st.advance <= 20.0

test "scaleX scales advance and ink, not height":
  let c = testCanvas()
  let m = c.measureTextBox(0, 0, 200, 200, "A", scaleX = 2.0)
  check m.advance == 24.0
  check close(m.width, 20.0)
  check close(m.height, 14.0)

test "absolute line height overrides the multiplier":
  let c = testCanvas()
  c.setLineHeightPx(40.0)
  let b = c.textBounds(10, 30, "A\nB")
  check close(b.h, 54.0) # -14 .. 40
  c.setLineHeight(1.2)
  check close(c.textBounds(10, 30, "A\nB").h, 38.0)

test "measureText reports advance, ink, breaks, size":
  let c = testCanvas()
  let m = c.measureText("A\nB")
  check m.advance == 14.0
  check close(m.width, 10.0)
  check close(m.height, 38.0)
  check m.lineCount == 2
  check m.sizePx == 20.0

test "clip keeps paint inside the box":
  let a = testCanvas()
  discard a.fillTextBox(10, 30, 15, 40, "AB", thaLeft, tvaTop, false,
    toClip)
  check a.surface.getPixel(27, 39).r > 0.9 # B ink would sit here
  let b = testCanvas()
  discard b.fillTextBox(10, 30, 15, 40, "AB", thaLeft, tvaTop, false,
    toVisible)
  check b.surface.getPixel(27, 39).r < 0.1
  check b.surface.getPixel(15, 35).r < 0.1 # A ink in both
  check a.surface.getPixel(15, 35).r < 0.1

test "stateless box matches stateful pixels":
  let data = buildTestFont()
  let a = newCanvas(120, 120)
  a.clear(rgb(255, 255, 255))
  discard a.createFontMem("t", data)
  a.setFontFace("t")
  a.setFontSize(20.0)
  a.setFillColor(rgbf(0, 0, 0))
  discard a.fillTextBox(10, 40, 80, 60, "A B A", thaJustify)
  let font = loadFontBytes(data)
  let b = newCanvas(120, 120)
  b.clear(rgb(255, 255, 255))
  b.setFillColor(rgbf(0, 0, 0))
  discard b.fillTextBox(font, 20.0, 10, 40, 80, 60, "A B A",
    thaJustify)
  check a.encodePng() == b.encodePng()

test "center and right position lines within the box":
  let font = loadFontBytes(buildTestFont())
  let cb = layoutBox(font, 20.0, "A", 0.0, 1.2, 0.0, 46.0, 0.0,
    thaCenter, tvaTop, false, toVisible, tfNone, 1.0, [])
  check close(cb.lay.lines[0].glyphs[0].x, 17.0) # (46-12)/2
  let rb = layoutBox(font, 20.0, "A", 0.0, 1.2, 0.0, 46.0, 0.0,
    thaRight, tvaTop, false, toVisible, tfNone, 1.0, [])
  check close(rb.lay.lines[0].glyphs[0].x, 34.0) # 46-12
  let c = testCanvas()
  let bb = c.textBoxBounds(10, 50, 46, 60, "A", thaCenter, tvaTop,
    false)
  check close(bb.x, 27.0) and close(bb.w, 10.0)

test "justify ink spans from first to last word":
  let c = testCanvas()
  let b = c.textBoxBounds(0, 50, 46, 60, "A B", thaJustify, tvaTop,
    false)
  check close(b.x, 0.0) and close(b.w, 40.0) # A at 0, B ends 32+8

test "line clamp keeps the head, ellipsis trims the tail":
  let c = testCanvas()
  var o = TextBoxOpts(maxW: 20, maxLines: 2)
  let m = c.measureTextBox(0, 0, "A\nB\nC", o)
  check m.lineCount == 2
  o = TextBoxOpts(maxW: 20, maxLines: 1, overflow: toEllipsis)
  let e = c.measureTextBox(0, 0, "AB\nCD", o)
  check e.lineCount == 1
  check e.advance == 10.0 # "AB" -> "A…" (22) -> "…" (10)
  o = TextBoxOpts(maxW: 20, maxLines: 1)
  let cut = c.measureTextBox(0, 0, "AB\nCD", o)
  check cut.lineCount == 1
  check cut.advance == 26.0 # silent cut: no trimming

test "custom ellipsis marker":
  let c = testCanvas()
  var o = TextBoxOpts(maxW: 20, overflow: toEllipsis, ellipsis: ">")
  let m = c.measureTextBox(0, 0, "AB", o)
  check m.advance == 10.0 # "A>" is 22, ">" alone is 10

test "fit honors min and max size bounds":
  let c = testCanvas()
  var o = TextBoxOpts(maxW: 20, fit: tfShrink, minSize: 18.0)
  let mn = c.measureTextBox(0, 0, "AB", o)
  check mn.sizePx == 18.0 # floor wins over fitting (19.5 needs 15)
  o = TextBoxOpts(maxW: 20, fit: tfStretch, maxSize: 25.0)
  let mx = c.measureTextBox(0, 0, "A", o)
  check mx.sizePx == 25.0 # ceiling wins over filling (33)

test "paragraph gap spreads baselines":
  let c = testCanvas()
  var o = TextBoxOpts(maxW: 200, va: tvaBaseline, paragraphGap: 10.0)
  let b = c.textBoxBounds(0, 30, "A\nB", o)
  check close(b.y, 16.0) # A ink top stays
  check close(b.h, 48.0) # -14 .. (24 + 10 gap) + 10 B ink

test "first-line indent shifts and narrows":
  let c = testCanvas()
  var o = TextBoxOpts(maxW: 200, firstLineIndent: 10.0)
  let b = c.textBoxBounds(0, 30, "A", o)
  check close(b.x, 10.0)
  o = TextBoxOpts(maxW: 30, firstLineIndent: 10.0)
  let m = c.measureTextBox(0, 0, "A B", o)
  check m.lineCount == 2 # first line budgets 30 - 10 = 20
  let bl = layoutBoxOpts(loadFontBytes(buildTestFont()), 20.0, "A B",
    0.0, 1.2, 0.0, o, [])
  check close(bl.lay.lines[0].glyphs[0].x, 10.0)
  check close(bl.lay.lines[1].glyphs[0].x, 0.0)

test "pre-wrap preserves space runs":
  let c = testCanvas()
  var o = TextBoxOpts(maxW: 50, whiteSpace: twPreWrap)
  let m = c.measureTextBox(0, 0, "A  B", o)
  check m.lineCount == 1
  check m.advance == 46.0 # 12 + two spaces + 14
  let n = TextBoxOpts(maxW: 50)
  check c.measureTextBox(0, 0, "A  B", n).advance == 36.0
  o = TextBoxOpts(maxW: 40, whiteSpace: twPreWrap)
  let w = c.measureTextBox(0, 0, "A  B", o)
  check w.lineCount == 2 # "A" then "B"

test "tabs stop at multiples":
  var o = TextBoxOpts(maxW: 300, tabWidth: 40.0)
  let bl = layoutBoxOpts(loadFontBytes(buildTestFont()), 20.0, "A\tB",
    0.0, 1.2, 0.0, o, [])
  check bl.lay.lines.len == 1
  check bl.lay.lines[0].glyphs.len == 5 # A + 3 spaces + B
  # A ends at 12, next stop is 40: 3 spaces (30) put B at 42.
  check close(bl.lay.lines[0].glyphs[4].x, 42.0)

test "break-word hyphenates over-wide words":
  let c = testCanvas()
  var o = TextBoxOpts(maxW: 25, breakWord: true)
  let m = c.measureTextBox(0, 0, "AB", o)
  check m.lineCount == 2
  let bl = layoutBoxOpts(loadFontBytes(buildTestFont()), 20.0, "AB",
    0.0, 1.2, 0.0, o, [])
  check bl.lay.lines[0].advance == 22.0 # "A-"
  check bl.lay.lines[1].advance == 14.0 # "B"
  o = TextBoxOpts(maxW: 25, breakWord: true, hyphenChar: "")
  let b = c.measureTextBox(0, 0, "AB", o)
  check b.lineCount == 2
  o = TextBoxOpts(maxW: 25)
  check c.measureTextBox(0, 0, "AB", o).lineCount == 1 # overflow

test "shape cache hits equal direct shaping":
  let font = loadFontBytes(buildTestFont())
  let cache = newShapeCache()
  let a = shapeCached(font, 20.0, "AB", 0.0, [], cache)
  let b = shapeCached(font, 20.0, "AB", 0.0, [], cache)
  check a.advance == b.advance
  check a.glyphs.len == b.glyphs.len
  check a.glyphs[1].x == b.glyphs[1].x
  # Mutating a hit never corrupts later hits.
  var m = a
  m.glyphs[0].x = 999.0
  m.advance = 999.0
  let c = shapeCached(font, 20.0, "AB", 0.0, [], cache)
  check c.advance == 26.0
  check c.glyphs[0].x == 0.0
  let d = shapeCached(font, 20.0, "AB", 0.0, [], nil)
  check d.advance == 26.0

test "selection rects cover byte ranges per line":
  let font = loadFontBytes(buildTestFont())
  let lay = layoutText(font, 20.0, "AB")
  let r = selectionRects(lay, 0, 0, 0, 1)
  check r.len == 1
  check close(r[0].x, 0.0) and close(r[0].w, 12.0)
  check close(r[0].y, -14.0) and close(r[0].h, 14.0)
  check selectionRects(lay, 0, 1, 0, 1).len == 0 # empty range
  check selectionRects(lay, 0, 1, 0, 0) == selectionRects(lay, 0, 0,
    0, 1) # reversed normalizes
  let two = layoutText(font, 20.0, "A\nB")
  let rr = selectionRects(two, 0, 0, 1, 1)
  check rr.len == 2
  check close(rr[0].x, 0.0) and close(rr[0].w, 12.0)
  check close(rr[1].x, 0.0) and close(rr[1].w, 14.0)

test "fallback covers missing characters per rune":
  let fontA = loadFontBytes(buildTestFontSingle(0x41u16))
  let fontB = loadFontBytes(buildTestFontSingle(0x42u16))
  check fontA.shaper.hasGlyph(0x41u32)
  check not fontA.shaper.hasGlyph(0x42u32)
  let noFb = layoutText(fontA, 20.0, "AB")
  check noFb.lines[0].advance == 22.0 # 12 + .notdef 10
  check not noFb.lines[0].glyphs[1].hasInk
  let lay = layoutText(fontA, 20.0, "AB", 0.0, 1.2, [], 0.0, [fontB])
  check lay.lines[0].advance == 24.0 # 12 + 12
  check lay.lines[0].glyphs.len == 2
  check lay.lines[0].glyphs[0].font == nil
  check lay.lines[0].glyphs[1].font == fontB
  check lay.lines[0].glyphs[1].cluster == 1u32
  check lay.lines[0].glyphs[1].hasInk
  # Uncovered anywhere stays primary .notdef.
  let miss = layoutText(fontA, 20.0, "A?", 0.0, 1.2, [], 0.0, [fontB])
  check miss.lines[0].advance == 22.0
  check miss.lines[0].glyphs[1].font == nil

test "first covering fallback wins":
  let fontA = loadFontBytes(buildTestFontSingle(0x41u16))
  let fontB1 = loadFontBytes(buildTestFontSingle(0x42u16))
  let fontB2 = loadFontBytes(buildTestFontSingle(0x42u16))
  let lay = layoutText(fontA, 20.0, "AB", 0.0, 1.2, [], 0.0,
    [fontB1, fontB2])
  check lay.lines[0].glyphs[1].font == fontB1

test "glue characters never start a run":
  let fontA = loadFontBytes(buildTestFontSingle(0x41u16))
  let fontB = loadFontBytes(buildTestFontSingle(0x42u16))
  let lay = layoutText(fontA, 20.0, "A\u0301B", 0.0, 1.2, [], 0.0,
    [fontB])
  check lay.lines[0].glyphs.len == 3
  check lay.lines[0].glyphs[1].font == nil # acute glued to A run
  check lay.lines[0].glyphs[2].font == fontB

test "stateful fallback draws both fonts":
  let c = newCanvas(120, 120)
  c.clear(rgb(255, 255, 255))
  discard c.createFontMem("a", buildTestFontSingle(0x41u16))
  discard c.createFontMem("b", buildTestFontSingle(0x42u16))
  c.setFontFace("a")
  c.setFallbackFonts("b")
  c.setFontSize(20.0)
  c.setFillColor(rgbf(0, 0, 0))
  check c.fillText(10, 30, "AB") == 24.0
  check c.surface.getPixel(15, 25).r < 0.1 # A ink (primary)
  check c.surface.getPixel(27, 25).r < 0.1 # B ink (fallback)
  let fontB = loadFontBytes(buildTestFontSingle(0x42u16))
  let d = newCanvas(120, 120)
  d.clear(rgb(255, 255, 255))
  d.setFillColor(rgbf(0, 0, 0))
  let fontA = loadFontBytes(buildTestFontSingle(0x41u16))
  discard d.fillText(fontA, 20.0, 10, 30, "AB", thaLeft, tvaBaseline,
    0.0, 1.2, 0.0, [], [fontB])
  check d.surface.getPixel(27, 25).r < 0.1

test "spans mix sizes in one line":
  let font = loadFontBytes(buildTestFont())
  let spans = [TextSpan(first: 1, last: 2, size: 30.0)]
  let lay = layoutSpans(font, 20.0, "AB", spans)
  check lay.lines[0].advance == 33.0 # 12 + 21
  check lay.lines[0].glyphs[0].size == 0.0
  check lay.lines[0].glyphs[1].size == 30.0
  check close(lay.lines[0].glyphs[1].x, 12.0)

test "spans mix fonts and colors":
  let font = loadFontBytes(buildTestFont())
  let fontB = loadFontBytes(buildTestFontSingle(0x42u16))
  let spans = [TextSpan(first: 1, last: 2, font: fontB,
    hasColor: true, color: rgbf(1, 0, 0))]
  let lay = layoutSpans(font, 20.0, "AB", spans)
  check lay.lines[0].advance == 24.0 # 12 + triangle 12
  check lay.lines[0].glyphs[1].font == fontB
  check lay.lines[0].glyphs[1].hasColor
  check lay.lines[0].glyphs[0].hasColor == false

test "span backgrounds group pen ranges with band geometry":
  let font = loadFontBytes(buildTestFont())
  let spans = [markSpan(1, 2, rgbf(1, 1, 0))]
  let lay = layoutSpans(font, 20.0, "AB", spans)
  check lay.lines[0].glyphs[0].bg.hasPaint == false
  check lay.lines[0].glyphs[1].bg.hasPaint
  let groups = spanBgGroups(lay, 0)
  check groups.len == 1
  # B pen is 12..26; default mark pads 2/1 expand the band.
  check close(groups[0].x0, 10.0) and close(groups[0].x1, 28.0)
  check close(groups[0].y0, -17.0) and close(groups[0].y1, 5.0)
  # Geometry never moves the glyphs or the advance.
  let plain = layoutSpans(font, 20.0, "AB", [])
  check lay.lines[0].advance == plain.lines[0].advance
  check lay.lines[0].glyphs[1].x == plain.lines[0].glyphs[1].x

test "span backgrounds paint behind glyphs":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(120, 60)
  c.clear(rgb(255, 255, 255))
  c.setFillColor(rgbf(0, 0, 0))
  discard c.fillSpans(font, 20.0, 10, 30, "AB",
    [markSpan(1, 2, rgbf(1, 1, 0))])
  let overBg = c.surface.getPixel(29, 15)
  check overBg.r > 0.9 and overBg.g > 0.9 and overBg.b < 0.1
  let noBg = c.surface.getPixel(15, 15)
  check noBg.r > 0.9 and noBg.g > 0.9 and noBg.b > 0.9
  let inkOverBg = c.surface.getPixel(29, 25)
  check inkOverBg.r < 0.1 and inkOverBg.g < 0.1 and
    inkOverBg.b < 0.1

test "span backgrounds split across wrapped lines":
  let font2 = loadFontBytes(buildTestFont())
  let o = TextBoxOpts(maxW: 20.0, ha: thaLeft, va: tvaTop)
  let spans = [markSpan(0, 3, rgbf(1, 1, 0), 0.0, 0.0, 0.0)]
  let bl = layoutBoxSpans(font2, 20.0, "A B", spans, 0.0, 1.2,
    0.0, o, [], [])
  check bl.lay.lines.len == 2
  let g0 = spanBgGroups(bl.lay, 0)
  let g1 = spanBgGroups(bl.lay, 1)
  check g0.len == 1 and g1.len == 1
  check close(g0[0].x1 - g0[0].x0, 12.0)
  check close(g1[0].x1 - g1[0].x0, 14.0)
  var d = newCanvas(120, 80)
  d.clear(rgb(255, 255, 255))
  d.setFillColor(rgbf(0, 0, 0))
  discard d.fillSpanBox(font2, 20.0, 10, 10, "A B", spans, o)
  let top = d.surface.getPixel(12, 10)
  check top.r > 0.9 and top.g > 0.9 and top.b < 0.1
  let gap = d.surface.getPixel(12, 30)
  check gap.r > 0.9 and gap.g > 0.9 and gap.b > 0.9
  let bottom = d.surface.getPixel(12, 34)
  check bottom.r > 0.9 and bottom.g > 0.9 and bottom.b < 0.1

test "gradient span backgrounds paint":
  let font = loadFontBytes(buildTestFont())
  var c = newCanvas(120, 60)
  c.clear(rgb(255, 255, 255))
  c.setFillColor(rgbf(0, 0, 0))
  let g = linearGradient(0, 0, 40, 0, rgbf(1, 0, 0), rgbf(0, 0, 1))
  discard c.fillSpans(font, 20.0, 10, 30, "AB",
    [paintSpan(0, 2, g)])
  let p = c.surface.getPixel(15, 15)
  check not (p.r > 0.9 and p.g > 0.9 and p.b > 0.9)

test "span box draws mixed colors":
  let c = newCanvas(120, 120)
  c.clear(rgb(255, 255, 255))
  let font = loadFontBytes(buildTestFont())
  let spans = [TextSpan(first: 1, last: 2, hasColor: true,
    color: rgbf(1, 0, 0))]
  var o = TextBoxOpts(maxW: 200, boxH: 40, va: tvaBaseline)
  discard c.fillSpanBox(font, 20.0, 10, 30, "AB", spans, o)
  let aPx = c.surface.getPixel(15, 25)
  check aPx.r < 0.1 and aPx.g < 0.1 and aPx.b < 0.1 # A layout-black
  let bPx = c.surface.getPixel(29, 25)
  check bPx.r > 0.9 and bPx.g < 0.1 and bPx.b < 0.1 # B span-red

test "span justify and measure":
  let c = testCanvas()
  let font = loadFontBytes(buildTestFont())
  let spans = [TextSpan(first: 2, last: 3, size: 30.0)]
  var o = TextBoxOpts(maxW: 56, ha: thaJustify)
  let m = c.measureSpanBox(font, 20.0, 0, 0, "A B", spans, o)
  check m.lineCount == 1
  # A(12) + space(10) + B@30(21) = 43 natural, spread to 56.
  let bl = layoutBoxSpans(font, 20.0, "A B", spans, 0.0, 1.2, 0.0,
    o, [], [])
  check bl.lay.lines[0].advance == 56.0
  check close(bl.lay.lines[0].glyphs[2].x, 35.0) # 22 + extra 13

test "hit test maps points to glyphs":
  let font = loadFontBytes(buildTestFont())
  let lay = layoutText(font, 20.0, "AB")
  let h0 = hitTest(lay, 5, -7)
  check h0.line == 0 and h0.index == 0 and h0.before
  check h0.byteIndex == 0
  check caretX(lay, h0) == 0.0
  let h1 = hitTest(lay, 20, -7)
  check h1.line == 0 and h1.index == 1 and not h1.before
  check h1.byteIndex == 1
  check caretX(lay, h1) == 26.0
  let h2 = hitTest(lay, 200, 500) # clamped to the last line/glyph
  check h2.line == 0 and h2.index == 1 and not h2.before

test "hit test covers wrapped lines and empties":
  let font = loadFontBytes(buildTestFont())
  let lay = layoutText(font, 20.0, "A\n\nB")
  check lay.lines.len == 3
  let h = hitTest(lay, 2, 30) # second line slot, empty
  check h.line == 1 and h.byteIndex == -1
  check caretX(lay, h) == 0.0
  let hb = hitTest(lay, 2, 60) # third line at 2.4 * 20 = 48..
  check hb.line == 2 and hb.byteIndex == 0

test "textHitBox works in box coordinates":
  let hc = testCanvas()
  var ho = TextBoxOpts(maxW: 200, boxH: 28, va: tvaMiddle)
  let hh = hc.textHitBox(5, 14, "AB", ho)
  check hh.line == 0 and hh.index == 0 and hh.byteIndex == 0

test "decorations paint rules, bounds ignore them":
  let c = testCanvas()
  var o = TextBoxOpts(maxW: 200, va: tvaBaseline, decor: tdUnderline)
  discard c.fillTextBox(10, 30, "A", o)
  check c.surface.getPixel(15, 31).r < 0.5 # rule row, in ink x
  let plain = testCanvas()
  let po = TextBoxOpts(maxW: 200, va: tvaBaseline)
  discard plain.fillTextBox(10, 30, "A", po)
  check plain.surface.getPixel(15, 31).r > 0.9
  let b = c.textBoxBounds(10, 30, "A", o)
  check close(b.y, 16.0) and close(b.h, 14.0) # rules ignored
  var s = TextBoxOpts(maxW: 200, va: tvaBaseline, decor: tdStrike)
  let st = testCanvas()
  discard st.fillTextBox(10, 30, "A A", s)
  check st.surface.getPixel(26, 24).r < 0.5 # inter-word gap, struck
  let nost = testCanvas()
  let no = TextBoxOpts(maxW: 200, va: tvaBaseline)
  discard nost.fillTextBox(10, 30, "A A", no)
  check nost.surface.getPixel(26, 24).r > 0.9

test "span lines stand taller with bigger spans":
  let font = loadFontBytes(buildTestFont())
  let spans = [TextSpan(first: 2, last: 3, size: 30.0)]
  let lay = layoutSpans(font, 20.0, "A\nB", spans)
  check lay.lineYs.len == 2
  check close(lay.lineYs[0], 0.0)
  # h0 = 20 * 1.2 = 24, h1 = 30 * 1.2 = 36:
  # 0.2 * 24 + 0.8 * 36 = 33.6 (uniform would be 24).
  check close(lay.lineYs[1], 33.6)
  # A ink -14..0, B@30 ink -15..0: -14 .. 33.6 = 47.6 high.
  check close(layoutBounds(lay, thaLeft).h, 47.6)

test "absolute line height stays uniform for spans":
  let font = loadFontBytes(buildTestFont())
  let spans = [TextSpan(first: 2, last: 3, size: 30.0)]
  let lay = layoutSpans(font, 20.0, "A\nB", spans, 0.0, 1.2, [],
    40.0)
  check lay.lineYs.len == 2
  check close(lay.lineYs[1], 40.0)

test "variable boxes move ink and hit lines":
  let font = loadFontBytes(buildTestFont())
  let spans = [TextSpan(first: 2, last: 3, size: 30.0)]
  let lay = layoutSpans(font, 20.0, "A\nB", spans)
  # Midpoint between baselines 0 and 33.6 is 16.8.
  check hitTest(lay, 2, 10).line == 0
  check hitTest(lay, 2, 20).line == 1 # uniform step would say 0
  let c = testCanvas()
  discard c.fillSpans(10, 30, "A\nB", spans)
  # Second baseline lands at 63.6, B@30 ink spans ~48.6..63.6.
  var dark = false
  for x in 10 .. 30:
    if c.surface.getPixel(x, 58).r < 0.5:
      dark = true
  check dark # uniform layout leaves this row blank (ink ends at 54)
  for x in 10 .. 30:
    check c.surface.getPixel(x, 46).r > 0.9 # gap row

test "selection fallback uses the line's own size":
  let font = loadFontBytes(buildTestFont())
  let spans = [TextSpan(first: 2, last: 3, size: 30.0)]
  let lay = layoutSpans(font, 20.0, "A\n ", spans)
  let r = selectionRects(lay, 1, 0, 1, 1)
  check r.len == 1
  # Inkless space line at 33.6 with size 30: 33.6 - 24 .. + 6.
  check close(r[0].y, 9.6) and close(r[0].h, 30.0)
  check close(r[0].w, 15.0) # space at 30 advances 15

test "span box folds paragraph gap into baselines":
  let font = loadFontBytes(buildTestFont())
  let spans = [TextSpan(first: 2, last: 3, size: 30.0)]
  var o = TextBoxOpts(maxW: 200, va: tvaBaseline, paragraphGap: 10.0)
  let bl = layoutBoxSpans(font, 20.0, "A\nB", spans, 0.0, 1.2, 0.0,
    o, [], [])
  check close(bl.lay.lineYs[1], 43.6) # 33.6 + 10 gap
  check close(layoutBounds(bl.lay, thaLeft).h, 57.6) # -14 .. 43.6

test "justify spreads CJK without spaces":
  let font = loadFontBytes(buildTestFont())
  # Two sun glyphs: 12 + 12 = 24 natural, one slot takes 16.
  let cjk = justifyLine(font, 20.0, "日日", 0.0, 40.0, [])
  check cjk.advance == 40.0
  check cjk.glyphs.len == 2
  check close(cjk.glyphs[1].x, 28.0)
  # A spaceless Latin word spreads like a CJK one (sole lines
  # justify); only single glyphs come back plain.
  let ab = justifyLine(font, 20.0, "AB", 0.0, 40.0, [])
  check ab.advance == 40.0 # 12 + 14 = 26, gap takes 14
  check close(ab.glyphs[1].x, 26.0)
  check justifyLine(font, 20.0, "A", 0.0, 40.0, []).advance == 12.0
  # CJK words with spaces still spread at word boundaries.
  let words = justifyLine(font, 20.0, "日 本", 0.0, 40.0, [])
  check words.advance == 40.0 # 12 + 10 + 12 = 34, gap takes 6
  check close(words.glyphs[2].x, 28.0)
  # A boundary touching CJK on either side spreads.
  let mixed = justifyLine(font, 20.0, "A日", 0.0, 40.0, [])
  check mixed.advance == 40.0
  check close(mixed.glyphs[1].x, 28.0)

test "CJK spread keeps marks glued":
  let font = loadFontBytes(buildTestFont())
  let m = justifyLine(font, 20.0, "日" & "́", 0.0, 40.0, [])
  check m.glyphs.len == 2
  check m.advance == 12.0 # no slot into the mark: stays plain
  # Fallback mark offset (-600 units over the 12px base) glues the
  # mark at the base origin. Older harfnim left the offset at zero,
  # floating the mark after the base at 12.0.
  check close(m.glyphs[1].x, 0.0)

test "span justify spreads CJK glyphs":
  let font = loadFontBytes(buildTestFont())
  let spans = [TextSpan(first: 3, last: 6, hasColor: true,
    color: rgbf(1, 0, 0))]
  var o = TextBoxOpts(maxW: 40, ha: thaJustify)
  let bl = layoutBoxSpans(font, 20.0, "日日", spans, 0.0, 1.2, 0.0,
    o, [], [])
  check bl.lay.lines[0].advance == 40.0
  check close(bl.lay.lines[0].glyphs[1].x, 28.0)
  check not bl.lay.lines[0].glyphs[0].hasColor
  check bl.lay.lines[0].glyphs[1].hasColor
  check bl.lay.lines[0].glyphs[1].cluster == 3u32

test "sole CJK word justifies in a box":
  let font = loadFontBytes(buildTestFont())
  let bl = layoutBox(font, 20.0, "日日", 0.0, 1.2, 0.0, 40.0, 0.0,
    thaJustify, tvaTop, false, toVisible, tfNone, 1.0, [])
  check bl.lay.lines[0].advance == 40.0
  check close(bl.lay.lines[0].glyphs[1].x, 28.0)

test "justified CJK inks both box edges":
  let c = testCanvas()
  discard c.fillTextBox(10, 30, 40, 60, "日日", thaJustify)
  check c.surface.getPixel(15, 35).r < 0.1 # first sun at 10..20
  check c.surface.getPixel(42, 35).r < 0.1 # second at 38..48

test "soft hyphens break without breakWord":
  let font = loadFontBytes(buildTestFont())
  # Stripped "ABAB" is 52 wide; "AB" + "-" is 36, fits 40.
  var o = TextBoxOpts(maxW: 40)
  let bl = layoutBoxOpts(font, 20.0, "AB­AB", 0.0, 1.2, 0.0, o,
    [], [])
  check bl.lay.lines.len == 2
  check bl.lay.lines[0].advance == 36.0
  check bl.lay.lines[1].advance == 26.0
  # No shy, no breakWord: the over-wide word overflows whole
  # ("ABAB" kerns its BA pair: 50, not 52).
  let whole = layoutBoxOpts(font, 20.0, "ABAB", 0.0, 1.2, 0.0, o,
    [], [])
  check whole.lay.lines.len == 1
  check whole.lay.lines[0].advance == 50.0

test "soft-hyphen break inks the next baseline":
  let font = loadFontBytes(buildTestFont())
  let c = testCanvas()
  discard c.fillTextBox(font, 20.0, 10, 30, 40, 60, "AB­AB",
    thaLeft, tvaBaseline)
  # Line 2 "AB" sits at baseline 54; unbroken text ends at row 30.
  check c.surface.getPixel(14, 50).r < 0.1
  let flat = testCanvas()
  discard flat.fillTextBox(10, 30, 40, 60, "ABAB", thaLeft,
    tvaBaseline)
  check flat.surface.getPixel(14, 50).r > 0.9

test "emergency breaks fall back past soft hyphens":
  let font = loadFontBytes(buildTestFont())
  # "AB-" is 36 wide: no shy break fits 30, so rune fragments win.
  var o = TextBoxOpts(maxW: 30, breakWord: true)
  let bl = layoutBoxOpts(font, 20.0, "AB­AB", 0.0, 1.2, 0.0, o,
    [], [])
  check bl.lay.lines.len == 3
  check bl.lay.lines[0].advance == 22.0 # "A-"
  check bl.lay.lines[1].advance == 24.0 # "B-"
  check bl.lay.lines[2].advance == 26.0 # "AB"

test "span words break at soft hyphens":
  let font = loadFontBytes(buildTestFont())
  let spans = [TextSpan(first: 4, last: 6, hasColor: true,
    color: rgbf(1, 0, 0))]
  var o = TextBoxOpts(maxW: 40)
  let bl = layoutBoxSpans(font, 20.0, "AB­AB", spans, 0.0, 1.2,
    0.0, o, [], [])
  check bl.lay.lines.len == 2
  check bl.lay.lines[0].advance == 36.0
  check not bl.lay.lines[0].glyphs[0].hasColor
  check bl.lay.lines[1].advance == 26.0
  check bl.lay.lines[1].glyphs[0].hasColor

test "plain layouts strip soft hyphens":
  let font = loadFontBytes(buildTestFont())
  let lay = layoutText(font, 20.0, "A­B")
  check lay.lines[0].advance == 26.0 # not 36 with tofu
  check lay.lines[0].glyphs[1].cluster == 3u32
  let spans = [TextSpan(first: 0, last: 1)]
  let sl = layoutSpans(font, 20.0, "A­B", spans)
  check sl.lines[0].advance == 26.0
  check sl.lines[0].glyphs[1].cluster == 3u32

test "kerning applies by default, -kern opts out":
  let font = loadFontBytes(buildTestFont())
  # B(14) + A(12) - kern(2) = 24; adjacent "AB" stays 26.
  check layoutText(font, 20.0, "BA").lines[0].advance == 24.0
  check layoutText(font, 20.0, "AB").lines[0].advance == 26.0
  let plain = layoutText(font, 20.0, "BA", 0.0, 1.2,
    [parseFeature("-kern")])
  check plain.lines[0].advance == 26.0

test "justified kern survives chunk boundaries":
  let font = loadFontBytes(buildTestFont())
  let j = justifyLine(font, 20.0, "BA", 0.0, 40.0, [])
  check j.advance == 40.0 # natural 24, gap takes 16
  check close(j.glyphs[1].x, 28.0) # kerned 12 + 16, not 26
  let bl = layoutBox(font, 20.0, "BA", 0.0, 1.2, 0.0, 40.0, 0.0,
    thaJustify, tvaTop, false, toVisible, tfNone, 1.0, [])
  check bl.lay.lines[0].advance == 40.0
  check close(bl.lay.lines[0].glyphs[1].x, 28.0)
  let left = layoutBox(font, 20.0, "BA", 0.0, 1.2, 0.0, 40.0,
    0.0, thaLeft, tvaTop, false, toVisible, tfNone, 1.0, [])
  check left.lay.lines[0].advance == 24.0 # same natural

test "kerned ink shifts pixels and bounds":
  let c = testCanvas()
  let b = c.textBounds(10, 30, "BA")
  check close(b.w, 22.0) # B ink 10..18, A ink 22..32 (was 24..34)
  discard c.fillText(10, 30, "BA")
  check c.surface.getPixel(23, 29).r < 0.5 # in kerned A ink
  check c.surface.getPixel(33, 29).r > 0.5 # past it

test "bidi lays mixed lines in visual order":
  let font = loadFontBytes(buildTestFont())
  # "AB" + U+05D0 U+05D1: 12 + 14 + 10 + 14 = 50. L2 reverses
  # level runs in place: the Hebrew pair flips internally but
  # stays after the Latin pair.
  let lay = layoutText(font, 20.0, "AB\xD7\x90\xD7\x91")
  let ln = lay.lines[0]
  check ln.advance == 50.0
  check ln.glyphs.len == 4
  check ln.glyphs[0].gid == 1u32
  check ln.glyphs[0].cluster == 0u32
  check close(ln.glyphs[0].x, 0.0)
  check ln.glyphs[1].gid == 2u32
  check ln.glyphs[1].cluster == 1u32
  check close(ln.glyphs[1].x, 12.0)
  check ln.glyphs[2].gid == 4u32
  check ln.glyphs[2].cluster == 4u32
  check close(ln.glyphs[2].x, 26.0)
  check ln.glyphs[3].gid == 3u32
  check ln.glyphs[3].cluster == 2u32
  check close(ln.glyphs[3].x, 40.0)

test "bidi auto-detects an RTL paragraph":
  let font = loadFontBytes(buildTestFont())
  let lay = layoutText(font, 20.0, "\xD7\x90\xD7\x91")
  let ln = lay.lines[0]
  check ln.advance == 24.0
  check ln.glyphs.len == 2
  check ln.glyphs[0].gid == 4u32 # bet first visually
  check ln.glyphs[0].cluster == 2u32
  check ln.glyphs[1].gid == 3u32
  check ln.glyphs[1].cluster == 0u32
  # Leading Hebrew in an RTL paragraph pushes trailing Latin left:
  # "aleph A" renders A first (12 + 10).
  let mixed = layoutText(font, 20.0, "\xD7\x90A")
  check mixed.lines[0].advance == 22.0
  check mixed.lines[0].glyphs[0].gid == 1u32
  check mixed.lines[0].glyphs[0].cluster == 2u32
  check mixed.lines[0].glyphs[1].gid == 3u32
  check mixed.lines[0].glyphs[1].cluster == 0u32

test "bidi passes joiners to the shaper":
  let font = loadFontBytes(buildTestFont())
  # ZWJ is BN and X9 removes it, but it steers joining downstream,
  # so it rejoins its preceding run's substring instead of being
  # lost. This font hides it (no space glyph: deleted, zero
  # advance), so the joiner line must match the bare line exactly:
  # A(12) + aleph(10) = 22 with logical clusters.
  let bare = layoutText(font, 20.0, "A\xD7\x90")
  let joined = layoutText(font, 20.0, "A\xE2\x80\x8D\xD7\x90")
  check joined.lines[0].advance == bare.lines[0].advance
  check joined.lines[0].advance == 22.0
  check joined.lines[0].glyphs.len == bare.lines[0].glyphs.len
  check joined.lines[0].glyphs.len == 2
  check joined.lines[0].glyphs[1].cluster == 4u32

test "bidi drops X9 codes from output and map":
  let font = loadFontBytes(buildTestFont())
  # RLE + PDF wrap B: removed, so the advance matches "AB" and B
  # keeps its logical cluster past the removed byte.
  let lay = layoutText(font, 20.0, "A\xE2\x80\xAB" & "B\xE2\x80\xAC")
  let ln = lay.lines[0]
  check ln.advance == 26.0
  check ln.glyphs.len == 2
  check ln.glyphs[1].cluster == 4u32

test "bidi justification spreads in visual order":
  let font = loadFontBytes(buildTestFont())
  # "A" + space(.notdef 10) + aleph(10) = 32 natural; the gap
  # takes 10 and the Hebrew chunk rides it.
  let j = justifyLine(font, 20.0, "A \xD7\x90", 0.0, 42.0, [])
  check j.advance == 42.0
  check j.glyphs.len == 3
  check close(j.glyphs[2].x, 32.0)
  check j.glyphs[2].cluster == 2u32
  let bl = layoutBox(font, 20.0, "A \xD7\x90", 0.0, 1.2, 0.0,
    42.0, 0.0, thaJustify, tvaTop, false, toVisible, tfNone, 1.0,
    [])
  check bl.lay.lines[0].advance == 42.0
  check close(bl.lay.lines[0].glyphs[2].x, 32.0)

test "bidi ink and hit-testing follow the visual line":
  let c = testCanvas()
  discard c.fillText(10, 30, "AB\xD7\x90\xD7\x91")
  check c.surface.getPixel(11, 29).r < 0.5 # A ink 10..20
  check c.surface.getPixel(23, 29).r < 0.5 # B ink 22..30
  check c.surface.getPixel(33, 29).r > 0.5 # gap before bet at 36
  check c.surface.getPixel(37, 29).r < 0.5 # bet ink 36..48
  check c.surface.getPixel(51, 29).r < 0.5 # aleph ink 50..54
  let font = loadFontBytes(buildTestFont())
  let lay = layoutText(font, 20.0, "AB\xD7\x90\xD7\x91")
  let h = hitTest(lay, 37.0, 0.0)
  check h.byteIndex == 4 # logical bet, drawn third
  check close(caretAtByte(lay.lines[0], 4), 26.0) # bet's leading edge
  check close(caretAtByte(lay.lines[0], 2), 40.0) # aleph follows it
  check close(caretAtByte(lay.lines[0], 0), 0.0) # A sits first
  check close(caretAtByte(lay.lines[0], 6), 50.0) # past the end

test "spans follow visual order with logical clusters":
  let font = loadFontBytes(buildTestFont())
  # "AB" + aleph + bet: 12 + 14 + 10 + 14 = 50. The span covers
  # B (bytes 1..2); styles ride the visual glyphs.
  let spans = [TextSpan(first: 1, last: 2, hasColor: true,
    color: rgbf(1, 0, 0))]
  let lay = layoutSpans(font, 20.0, "AB\xD7\x90\xD7\x91", spans)
  let ln = lay.lines[0]
  check ln.advance == 50.0
  check ln.glyphs.len == 4
  check ln.glyphs[0].gid == 1u32
  check ln.glyphs[0].cluster == 0u32
  check not ln.glyphs[0].hasColor
  check ln.glyphs[1].gid == 2u32
  check ln.glyphs[1].cluster == 1u32
  check ln.glyphs[1].hasColor
  check close(ln.glyphs[1].x, 12.0)
  check ln.glyphs[2].gid == 4u32 # bet before aleph visually
  check ln.glyphs[2].cluster == 4u32
  check not ln.glyphs[2].hasColor
  check close(ln.glyphs[2].x, 26.0)
  check ln.glyphs[3].gid == 3u32
  check ln.glyphs[3].cluster == 2u32
  check close(ln.glyphs[3].x, 40.0)

test "span split inside an RTL run reverses":
  let font = loadFontBytes(buildTestFont())
  # Single odd-level run: the span split must still emit visually
  # (bet first), not in logical piece order.
  let spans = [TextSpan(first: 0, last: 2, hasColor: true,
    color: rgbf(1, 0, 0))]
  let lay = layoutSpans(font, 20.0, "\xD7\x90\xD7\x91", spans)
  let ln = lay.lines[0]
  check ln.advance == 24.0
  check ln.glyphs.len == 2
  check ln.glyphs[0].gid == 4u32
  check ln.glyphs[0].cluster == 2u32
  check not ln.glyphs[0].hasColor
  check close(ln.glyphs[0].x, 0.0)
  check ln.glyphs[1].gid == 3u32
  check ln.glyphs[1].cluster == 0u32
  check ln.glyphs[1].hasColor
  check close(ln.glyphs[1].x, 14.0)

test "spans carry size across a direction boundary":
  let font = loadFontBytes(buildTestFont())
  # "A" + aleph with the aleph at 30px: 12 + 15 = 27.
  let spans = [TextSpan(first: 1, last: 3, size: 30.0)]
  let lay = layoutSpans(font, 20.0, "A\xD7\x90", spans)
  let ln = lay.lines[0]
  check ln.advance == 27.0
  check ln.glyphs.len == 2
  check ln.glyphs[0].gid == 1u32
  check ln.glyphs[0].size == 0.0
  check ln.glyphs[1].gid == 3u32
  check ln.glyphs[1].cluster == 1u32
  check ln.glyphs[1].size == 30.0
  check close(ln.glyphs[1].x, 12.0)
  # RTL paragraph: the trailing Latin "A" (bytes 2..3) draws first
  # and keeps its span color.
  let spansR = [TextSpan(first: 2, last: 3, hasColor: true,
    color: rgbf(1, 0, 0))]
  let layR = layoutSpans(font, 20.0, "\xD7\x90A", spansR)
  check layR.lines[0].advance == 22.0
  check layR.lines[0].glyphs[0].gid == 1u32
  check layR.lines[0].glyphs[0].cluster == 2u32
  check layR.lines[0].glyphs[0].hasColor
  check layR.lines[0].glyphs[1].gid == 3u32
  check layR.lines[0].glyphs[1].cluster == 0u32
  check not layR.lines[0].glyphs[1].hasColor

test "unspanned span layout matches plain visual order":
  let font = loadFontBytes(buildTestFont())
  let plain = layoutText(font, 20.0, "AB\xD7\x90\xD7\x91")
  let lay = layoutSpans(font, 20.0, "AB\xD7\x90\xD7\x91", [])
  check lay.lines[0].advance == plain.lines[0].advance
  check lay.lines[0].glyphs.len == plain.lines[0].glyphs.len
  for i in 0 ..< plain.lines[0].glyphs.len:
    check lay.lines[0].glyphs[i].gid == plain.lines[0].glyphs[i].gid
    check lay.lines[0].glyphs[i].cluster ==
      plain.lines[0].glyphs[i].cluster
    check close(lay.lines[0].glyphs[i].x, plain.lines[0].glyphs[i].x)
  let h = hitTest(lay, 30.0, 0.0)
  check h.byteIndex == 4 # visual bet, logical offset

test "span box lays out mixed lines in visual order":
  let font = loadFontBytes(buildTestFont())
  # "B" + space(.notdef 10) + aleph(10) = 34; the span covers the
  # aleph (bytes 2..4).
  let spans = [TextSpan(first: 2, last: 4, hasColor: true,
    color: rgbf(1, 0, 0))]
  var o = TextBoxOpts(maxW: 200, boxH: 40, va: tvaBaseline)
  let bl = layoutBoxSpans(font, 20.0, "B \xD7\x90", spans, 0.0, 1.2,
    0.0, o, [], [])
  check bl.lay.lines[0].advance == 34.0
  check bl.lay.lines[0].glyphs.len == 3
  check bl.lay.lines[0].glyphs[0].gid == 2u32
  check bl.lay.lines[0].glyphs[1].cluster == 1u32
  check bl.lay.lines[0].glyphs[2].gid == 3u32
  check bl.lay.lines[0].glyphs[2].cluster == 2u32
  check bl.lay.lines[0].glyphs[2].hasColor
  check close(bl.lay.lines[0].glyphs[2].x, 24.0)
  let c = testCanvas()
  discard c.fillSpanBox(font, 20.0, 10, 30, "B \xD7\x90", spans, o)
  let bPx = c.surface.getPixel(11, 29)
  check bPx.r < 0.1 and bPx.g < 0.1 and bPx.b < 0.1 # B layout-black
  let hPx = c.surface.getPixel(35, 29)
  check hPx.r > 0.9 and hPx.g < 0.1 # aleph span-red ink 34..38

test "span justify spreads a bidi line to the box":
  let font = loadFontBytes(buildTestFont())
  # "A" + space(10) + aleph@30(15) = 37 natural; the single gap
  # takes 5 and the Hebrew chunk rides it.
  let spans = [TextSpan(first: 2, last: 4, size: 30.0)]
  var o = TextBoxOpts(maxW: 42, ha: thaJustify)
  let bl = layoutBoxSpans(font, 20.0, "A \xD7\x90", spans, 0.0, 1.2,
    0.0, o, [], [])
  check bl.lay.lines[0].advance == 42.0
  check bl.lay.lines[0].glyphs.len == 3
  check bl.lay.lines[0].glyphs[2].size == 30.0
  check bl.lay.lines[0].glyphs[2].cluster == 2u32
  check close(bl.lay.lines[0].glyphs[2].x, 27.0)

test "inline image boxes ride the baseline":
  let font = loadFontBytes(buildTestFont())
  # "A" + U+FFFC placeholder carrying a 10x10 image: fitted to the
  # 20px size, so 12 + 20 = 32 with the box bottom on the baseline.
  let spans = [TextSpan(first: 1, last: 4,
    box: SpanBox(kind: sbkImage, imageId: 7, imageW: 10.0,
      imageH: 10.0))]
  let lay = layoutSpans(font, 20.0, "A\xE2\xBF\xBC", spans)
  let ln = lay.lines[0]
  check ln.advance == 32.0
  check ln.glyphs.len == 2
  check ln.glyphs[1].boxKind == sbkImage
  check ln.glyphs[1].cluster == 1u32
  check ln.glyphs[1].imageId == 7
  check close(ln.glyphs[1].x, 12.0)
  check close(ln.glyphs[1].y, -20.0)
  check close(ln.glyphs[1].boxW, 20.0)
  check close(ln.glyphs[1].boxH, 20.0)
  check ln.glyphs[1].size == 20.0 # row height channel follows
  check close(caretAtByte(ln, 1), 12.0)
  check hitTest(lay, 20.0, 0.0).byteIndex == 1

test "path boxes fit width and align to text ink":
  let font = loadFontBytes(buildTestFont())
  # Intrinsic 6x10 at 20px: 12 wide, 20 tall; bottom on baseline.
  var bp = Path()
  bp.moveTo(0, 0, identity())
  bp.lineTo(6, 0, identity())
  bp.lineTo(6, 10, identity())
  bp.closePath()
  let spans = [TextSpan(first: 1, last: 4,
    box: SpanBox(kind: sbkPath, path: bp, boxW: 6.0, boxH: 10.0))]
  let lay = layoutSpans(font, 20.0, "A\xE2\xBF\xBC", spans)
  check lay.lines[0].advance == 24.0
  check close(lay.lines[0].glyphs[1].x, 12.0)
  check close(lay.lines[0].glyphs[1].y, -20.0)
  # Centered on the A ink (-14..0, center -7): top lands at -17.
  let cs = [TextSpan(first: 1, last: 4,
    box: SpanBox(kind: sbkImage, imageId: 7, imageW: 10.0,
      imageH: 10.0), alignSelf: faCenter)]
  let cl = layoutSpans(font, 20.0, "A\xE2\xBF\xBC", cs)
  check cl.lines[0].advance == 32.0 # alignment never moves the pen
  check close(cl.lines[0].glyphs[1].y, -17.0)
  check close(cl.lines[0].glyphs[1].y1, 3.0)
  # Start/end flush to the ink box; stretch fills it.
  let ss = [TextSpan(first: 1, last: 4,
    box: SpanBox(kind: sbkImage, imageId: 7, imageW: 10.0,
      imageH: 10.0), alignSelf: faStart)]
  check close(layoutSpans(font, 20.0, "A\xE2\xBF\xBC", ss)
    .lines[0].glyphs[1].y, -14.0)
  let es = [TextSpan(first: 1, last: 4,
    box: SpanBox(kind: sbkImage, imageId: 7, imageW: 10.0,
      imageH: 10.0), alignSelf: faEnd)]
  check close(layoutSpans(font, 20.0, "A\xE2\xBF\xBC", es)
    .lines[0].glyphs[1].y, -20.0)
  let ts = [TextSpan(first: 1, last: 4,
    box: SpanBox(kind: sbkImage, imageId: 7, imageW: 10.0,
      imageH: 10.0), alignSelf: faStretch)]
  let tl = layoutSpans(font, 20.0, "A\xE2\xBF\xBC", ts)
  check close(tl.lines[0].glyphs[1].y, -14.0)
  check close(tl.lines[0].glyphs[1].boxH, 14.0)

test "flex center and end keep the natural advance":
  let font = loadFontBytes(buildTestFont())
  # "A B" natural 36 in a 56 box: center leads 10, end leads 20.
  var oc = TextBoxOpts(maxW: 56,
    flex: TextRowFlex(justify: fjCenter))
  let cl = layoutBoxSpans(font, 20.0, "A B", [], 0.0, 1.2, 0.0,
    oc, [], [])
  check cl.lay.lines[0].advance == 36.0
  check close(cl.lay.lines[0].glyphs[0].x, 10.0)
  check close(cl.lay.lines[0].glyphs[2].x, 32.0)
  var oe = TextBoxOpts(maxW: 56,
    flex: TextRowFlex(justify: fjEnd))
  let el = layoutBoxSpans(font, 20.0, "A B", [], 0.0, 1.2, 0.0,
    oe, [], [])
  check el.lay.lines[0].advance == 36.0
  check close(el.lay.lines[0].glyphs[0].x, 20.0)

test "space around and evenly share visual gaps":
  let font = loadFontBytes(buildTestFont())
  # Natural 36, free 20, one word boundary: around leads 10 and
  # shares 20; evenly leads 10 and shares 10.
  var oa = TextBoxOpts(maxW: 56,
    flex: TextRowFlex(justify: fjSpaceAround))
  let al = layoutBoxSpans(font, 20.0, "A B", [], 0.0, 1.2, 0.0,
    oa, [], [])
  check al.lay.lines[0].advance == 56.0
  check close(al.lay.lines[0].glyphs[0].x, 10.0)
  check close(al.lay.lines[0].glyphs[2].x, 52.0)
  var oe = TextBoxOpts(maxW: 56,
    flex: TextRowFlex(justify: fjSpaceEvenly))
  let el = layoutBoxSpans(font, 20.0, "A B", [], 0.0, 1.2, 0.0,
    oe, [], [])
  check el.lay.lines[0].advance == 56.0
  check close(el.lay.lines[0].glyphs[0].x, 10.0)
  check close(el.lay.lines[0].glyphs[2].x, 42.0)

test "gap opens fixed space at word boundaries":
  let font = loadFontBytes(buildTestFont())
  var o = TextBoxOpts(maxW: 200, flex: TextRowFlex(gap: 5.0))
  let bl = layoutBoxSpans(font, 20.0, "A B", [], 0.0, 1.2, 0.0,
    o, [], [])
  check bl.lay.lines[0].advance == 41.0 # 36 + one gap
  check close(bl.lay.lines[0].glyphs[2].x, 27.0)

test "grow absorbs leftover after its box":
  let font = loadFontBytes(buildTestFont())
  # Placeholder box (20 wide) + space + A: natural 42 in a 62 box;
  # the free 20 rides after the grow box.
  let spans = [TextSpan(first: 0, last: 3,
    box: SpanBox(kind: sbkImage, imageId: 7, imageW: 10.0,
      imageH: 10.0), flexGrow: 1.0)]
  var o = TextBoxOpts(maxW: 62,
    flex: TextRowFlex(justify: fjStart))
  let bl = layoutBoxSpans(font, 20.0, "\xE2\xBF\xBC A", spans, 0.0,
    1.2, 0.0, o, [], [])
  check bl.lay.lines[0].advance == 62.0
  check close(bl.lay.lines[0].glyphs[0].x, 0.0) # box stays put
  check close(bl.lay.lines[0].glyphs[2].x, 50.0) # A rides +20

test "bidi flex centers in visual order":
  let font = loadFontBytes(buildTestFont())
  # "A " + aleph natural 32 in a 42 box: everything shifts 5,
  # clusters stay logical.
  var o = TextBoxOpts(maxW: 42,
    flex: TextRowFlex(justify: fjCenter))
  let bl = layoutBoxSpans(font, 20.0, "A \xD7\x90", [], 0.0, 1.2,
    0.0, o, [], [])
  check bl.lay.lines[0].advance == 32.0
  check close(bl.lay.lines[0].glyphs[0].x, 5.0)
  check bl.lay.lines[0].glyphs[2].cluster == 2u32
  check close(bl.lay.lines[0].glyphs[2].x, 27.0)

test "inline image boxes draw pixels":
  let c = testCanvas()
  var green = newSeq[uint8](4 * 4 * 4)
  for i in 0 ..< 16:
    green[i * 4 + 1] = 255u8
    green[i * 4 + 3] = 255u8
  let id = c.createImageRGBA(4, 4, {}, green)
  check id != 0
  let spans = [TextSpan(first: 1, last: 4,
    box: SpanBox(kind: sbkImage, imageId: id, imageW: 4.0,
      imageH: 4.0))]
  discard c.fillSpans(10, 30, "A\xE2\xBF\xBC", spans)
  # Box rect spans canvas 22..42 x 10..30.
  let p = c.surface.getPixel(23, 29)
  check p.g > 0.9 and p.r < 0.1 and p.b < 0.1
  check c.surface.getPixel(41, 11).g > 0.9
  let past = c.surface.getPixel(43, 29)
  check past.g > 0.9 and past.r > 0.9 # white past the box

test "path boxes fill with the span color":
  let c = testCanvas()
  var bp = Path()
  bp.moveTo(0, 0, identity())
  bp.lineTo(10, 0, identity())
  bp.lineTo(10, 10, identity())
  bp.lineTo(0, 10, identity())
  bp.closePath()
  let spans = [TextSpan(first: 1, last: 4, hasColor: true,
    color: rgbf(1, 0, 0),
    box: SpanBox(kind: sbkPath, path: bp, boxW: 10.0, boxH: 10.0),
    size: 10.0)]
  discard c.fillSpans(10, 30, "A\xE2\xBF\xBC", spans)
  # Box rect spans canvas 22..32 x 20..30.
  let p = c.surface.getPixel(23, 29)
  check p.r > 0.9 and p.g < 0.1 and p.b < 0.1
  let between = c.surface.getPixel(21, 29)
  check between.r > 0.9 # white: A ink ends at 20, box starts at 22

test "column gap rides line boundaries, single lines unaffected":
  let font = loadFontBytes(buildTestFont())
  var o = TextBoxOpts(maxW: 200, colFlex: TextColFlex(gap: 6.0))
  let bl = layoutBoxOpts(font, 20.0, "A\nB", 0.0, 1.2, 0.0, o, [], [])
  check bl.lay.lines.len == 2
  check bl.lay.lineY(0) == 0.0
  check bl.lay.lineY(1) == 30.0 # 24 step + 6 gap
  let single = layoutBoxOpts(font, 20.0, "A", 0.0, 1.2, 0.0, o, [], [])
  check single.lay.lineY(0) == 0.0
  check close(single.shift, 13.984375) # legacy va (tvaTop default)

test "column justify distributes leftover box height":
  let font = loadFontBytes(buildTestFont())
  # 2 lines at step 24: block 48, boxH 100 leaves 52.
  let start = layoutBoxOpts(font, 20.0, "A\nB", 0.0, 1.2, 0.0,
    TextBoxOpts(maxW: 200, boxH: 100,
      colFlex: TextColFlex(justify: fjStart)), [], [])
  check start.lay.lineY(0) == 0.0
  check start.lay.lineY(1) == 24.0
  check start.shift == 0.0 # explicit justify owns the block
  let center = layoutBoxOpts(font, 20.0, "A\nB", 0.0, 1.2, 0.0,
    TextBoxOpts(maxW: 200, boxH: 100,
      colFlex: TextColFlex(justify: fjCenter)), [], [])
  check center.lay.lineY(0) == 26.0
  check center.lay.lineY(1) == 50.0
  check center.shift == 0.0
  let ends = layoutBoxOpts(font, 20.0, "A\nB", 0.0, 1.2, 0.0,
    TextBoxOpts(maxW: 200, boxH: 100,
      colFlex: TextColFlex(justify: fjEnd)), [], [])
  check ends.lay.lineY(0) == 52.0
  check ends.lay.lineY(1) == 76.0
  let between = layoutBoxOpts(font, 20.0, "A\nB", 0.0, 1.2, 0.0,
    TextBoxOpts(maxW: 200, boxH: 100,
      colFlex: TextColFlex(justify: fjSpaceBetween)), [], [])
  check between.lay.lineY(0) == 0.0
  check between.lay.lineY(1) == 76.0
  let around = layoutBoxOpts(font, 20.0, "A\nB", 0.0, 1.2, 0.0,
    TextBoxOpts(maxW: 200, boxH: 100,
      colFlex: TextColFlex(justify: fjSpaceAround)), [], [])
  check around.lay.lineY(0) == 26.0
  check around.lay.lineY(1) == 102.0
  let evenly = layoutBoxOpts(font, 20.0, "A\nB", 0.0, 1.2, 0.0,
    TextBoxOpts(maxW: 200, boxH: 100,
      colFlex: TextColFlex(justify: fjSpaceEvenly)), [], [])
  check evenly.lay.lineY(0) == 26.0
  check evenly.lay.lineY(1) == 76.0

test "inherited column justify keeps legacy vertical align":
  let font = loadFontBytes(buildTestFont())
  let bl = layoutBoxOpts(font, 20.0, "A\nB", 0.0, 1.2, 0.0,
    TextBoxOpts(maxW: 200, boxH: 100, va: tvaMiddle), [], [])
  check bl.lay.lineY(0) == 0.0
  check bl.lay.lineY(1) == 24.0
  # Union ink -13.984375..24 (A top quantized to 1/64, B bottom on
  # line 2): (100 - 37.984375) / 2 + 13.984375.
  check close(bl.shift, 44.9921875)

test "column justify needs a box height and leftover":
  let font = loadFontBytes(buildTestFont())
  let noH = layoutBoxOpts(font, 20.0, "A\nB", 0.0, 1.2, 0.0,
    TextBoxOpts(maxW: 200,
      colFlex: TextColFlex(justify: fjCenter)), [], [])
  check noH.lay.lineY(1) == 24.0 # no height: nothing to spread
  check close(noH.shift, 13.984375) # va still applies (A top 1/64)
  let full = layoutBoxOpts(font, 20.0, "A\nB", 0.0, 1.2, 0.0,
    TextBoxOpts(maxW: 200, boxH: 10,
      colFlex: TextColFlex(justify: fjCenter)), [], [])
  check full.lay.lineY(1) == 24.0 # overfull: no negative spread
  check full.shift == 0.0 # explicit justify still owns the block

test "column gap and justify compose":
  let font = loadFontBytes(buildTestFont())
  let bl = layoutBoxOpts(font, 20.0, "A\nB", 0.0, 1.2, 0.0,
    TextBoxOpts(maxW: 200, boxH: 100,
      colFlex: TextColFlex(justify: fjCenter, gap: 6.0)), [], [])
  # Grid [0, 30] + trailing 30 = 60 block, 40 free, centered.
  check bl.lay.lineY(0) == 20.0
  check bl.lay.lineY(1) == 50.0

test "span boxes honor column flex":
  let font = loadFontBytes(buildTestFont())
  let spans = [TextSpan(first: 0, last: 1, hasColor: true,
    color: rgbf(1, 0, 0))]
  var o = TextBoxOpts(maxW: 200, boxH: 100,
    colFlex: TextColFlex(justify: fjCenter, gap: 6.0))
  let bl = layoutBoxSpans(font, 20.0, "A\nB", spans, 0.0, 1.2, 0.0,
    o, [], [])
  # Span baselines split 0.2/0.8 in float, so compare with tolerance.
  check close(bl.lay.lineY(0), 20.0)
  check close(bl.lay.lineY(1), 50.0)
  check bl.shift == 0.0

test "centered column paints centered":
  let c = testCanvas()
  var o = TextBoxOpts(maxW: 200, boxH: 100,
    colFlex: TextColFlex(justify: fjCenter))
  discard c.fillTextBox(0, 0, "A", o)
  # Single line: block 24, free 76, baseline lands at 38, A ink 24..38.
  check c.surface.getPixel(6, 31).r < 0.1
  check c.surface.getPixel(6, 5).r > 0.9
