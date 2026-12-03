## Span background fills (`<mark>` for canvas text).
##
## Shows one-liner solid marks, marks combined with foreground colors,
## a gradient mark from any Paint, wrapped marks splitting per line in
## a span box, and padding/radius variants.
##
## Run: nim c -r examples/text_mark.nim -- /path/to/font.ttf [outDir]
## The font path can also come from the TEXT_FONT environment variable.

import std/os
import std/strutils
import nvg

proc caption(c: Canvas, x, y: float64, s: string) =
  c.save()
  c.setFontSize(14.0)
  c.setTextAlign(thaLeft, tvaBaseline)
  c.setLetterSpacing(0.0)
  c.setLineHeight(1.2)
  c.setFillColor(rgbf(0.4, 0.4, 0.4))
  discard c.fillText(x, y, s)
  c.restore()

proc markRange(s, word: string, c: Color, padX = 2.0, padY = 1.0,
    radius = 2.0): TextSpan =
  let first = s.find(word)
  markSpan(first, first + word.len, c, padX, padY, radius)

proc main(fontPath, outDir: string) =
  createDir(outDir)
  let c = newCanvas(960, 900)
  c.clear(rgb(255, 255, 255))
  let id = c.createFont("demo", fontPath)
  if id == 0:
    quit "cannot load font: " & fontPath
  c.setFontFace("demo")
  c.setFontSize(22.0)
  c.setLineHeight(1.5)
  c.setTextAlign(thaLeft, tvaBaseline)

  const S = "The quick brown fox jumps over the lazy dog"

  # --- One-liner marks over words. ---
  caption(c, 40, 34, "markSpan one-liners")
  c.setFillColor(rgbf(0.1, 0.1, 0.1))
  discard c.fillSpans(40, 70, S, [
    markRange(S, "quick", rgbf(1.0, 0.85, 0.3)),
    markRange(S, "lazy", rgbf(0.65, 0.9, 1.0)),
  ])

  # --- Marks compose with foreground colors. ---
  caption(c, 40, 130, "mark + foreground color")
  var red: TextSpan = markRange(S, "brown", rgbf(1.0, 0.85, 0.3))
  red.hasColor = true
  red.color = rgbf(0.75, 0.1, 0.1)
  var blue: TextSpan = markRange(S, "fox", rgbf(0.65, 0.9, 1.0))
  blue.hasColor = true
  blue.color = rgbf(0.1, 0.2, 0.7)
  c.setFillColor(rgbf(0.1, 0.1, 0.1))
  discard c.fillSpans(40, 166, S, [red, blue])

  # --- Any Paint works: linear-gradient mark. ---
  caption(c, 40, 226, "paintSpan with a linear gradient")
  let g = c.linearGradient(40, 0, 500, 0, rgbf(1.0, 0.5, 0.3),
    rgbf(0.4, 0.4, 1.0))
  let first = S.find("jumps")
  c.setFillColor(rgbf(0.1, 0.1, 0.1))
  discard c.fillSpans(40, 262, S,
    [paintSpan(first, first + "jumps".len, g, 2.0, 2.0, 4.0)])

  # --- Wrapped marks split per line like HTML. ---
  caption(c, 40, 322, "wrapped mark splits per fragment (span box)")
  let para = S & " " & S
  let whole = [markSpan(0, para.len, rgbf(1.0, 0.85, 0.3), 2.0, 2.0, 3.0)]
  c.setFillColor(rgbf(0.1, 0.1, 0.1))
  const wrapW = 440.0
  discard c.fillSpanBox(40, 338, para, whole,
    TextBoxOpts(maxW: wrapW))
  let m = c.measureSpanBox(40, 338, para, whole,
    TextBoxOpts(maxW: wrapW))
  let listY = 338 + float64(m.lineCount) * 22.0 * 1.5 + 40.0

  # --- Padding / radius variants. ---
  caption(c, 40, listY, "pad and radius variants")
  const T = "Pack my box with five dozen liquor jugs"
  let variants = [
    markRange(T, "box", rgbf(1.0, 0.85, 0.3), 0.0, 0.0, 0.0),
    markRange(T, "five", rgbf(1.0, 0.85, 0.3), 6.0, 1.0, 2.0),
    markRange(T, "liquor", rgbf(1.0, 0.85, 0.3), 4.0, 5.0, 9.0),
  ]
  c.setFillColor(rgbf(0.1, 0.1, 0.1))
  discard c.fillSpans(40, listY + 36, T, variants)

  c.savePng(outDir / "text_mark.png")
  echo "wrote ", outDir / "text_mark.png"

when isMainModule:
  var fontPath = getEnv("TEXT_FONT")
  var outDir = "examples/out"
  if paramCount() > 0:
    fontPath = paramStr(1)
  if paramCount() > 1:
    outDir = paramStr(2)
  if fontPath == "":
    quit "usage: text_mark [font.ttf] [outDir]  (or set TEXT_FONT)"
  main(fontPath, outDir)
