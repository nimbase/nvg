## Text on a path: rigid per-glyph placement along guides.
##
## Shows the four normal offsets on parallel straight guides, a
## middle-anchored circle, a wave guide with span colors, and
## scale-to-fit versus overflow on a short arc. Guides are stroked
## dashed gray so the placement reads directly.
##
## Run: nim c -r examples/text_curve.nim -- /path/to/font.ttf [outDir]
## The font path can also come from the TEXT_FONT environment variable.

import std/os
import std/math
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

proc strokeGuide(c: Canvas, g: Path) =
  c.save()
  c.beginPath()
  var first = true
  for cmd in g.commands:
    case cmd.kind
    of pcMoveTo:
      c.moveTo(cmd.p.x, cmd.p.y)
      first = false
    of pcLineTo:
      if first:
        c.moveTo(cmd.p.x, cmd.p.y)
        first = false
      else:
        c.lineTo(cmd.p.x, cmd.p.y)
    of pcCubicTo:
      if first:
        c.moveTo(cmd.c1.x, cmd.c1.y)
        first = false
      c.bezierTo(cmd.c1.x, cmd.c1.y, cmd.c2.x, cmd.c2.y,
        cmd.p2.x, cmd.p2.y)
    of pcClose:
      c.closePath()
    of pcWinding:
      discard
  c.setStrokeColor(rgbaf(0.5, 0.5, 0.5, 0.6))
  c.setStrokeWidth(1.0)
  c.setLineDash([6.0, 5.0], 0.0)
  c.stroke()
  c.restore()

proc lineGuide(x0, y, x1: float64): Path =
  result = Path()
  result.moveTo(x0, y, identity())
  result.lineTo(x1, y, identity())

proc waveGuide(x0, y, x1, amp, periods: float64): Path =
  result = Path()
  const n = 120
  for i in 0 .. n:
    let t = float64(i) / float64(n)
    let x = x0 + (x1 - x0) * t
    let yy = y + amp * sin(t * periods * 2.0 * PI)
    if i == 0:
      result.moveTo(x, yy, identity())
    else:
      result.lineTo(x, yy, identity())

proc main(fontPath, outDir: string) =
  createDir(outDir)
  let c = newCanvas(960, 1120)
  c.clear(rgb(255, 255, 255))
  let id = c.createFont("demo", fontPath)
  if id == 0:
    quit "cannot load font: " & fontPath
  c.setFontFace("demo")
  c.setFillColor(rgbf(0.1, 0.1, 0.1))

  # --- The four normal offsets on parallel straight guides. ---
  caption(c, 40, 34, "offsets: baseline, center, ascender, descender")
  const aligns = [tpaBaseline, tpaCenter, tpaAscender, tpaDescender]
  const names = ["baseline", "center", "ascender (inside)",
    "descender (outside)"]
  c.setFontSize(26.0)
  for i, al in aligns:
    let y = 80.0 + float64(i) * 70.0
    let g = lineGuide(200, y, 920)
    strokeGuide(c, g)
    caption(c, 40, y + 5, names[i])
    c.setFillColor(rgbf(0.1, 0.1, 0.1))
    discard c.fillTextOnPath(g, "Agfi 123", tpaStart, al)

  # --- Circle guide, middle anchored (guide starts at the bottom so
  # --- the centered text rides the top). ---
  caption(c, 40, 392, "circle, middle anchor")
  var circle = Path()
  circle.arc(480, 560, 130, PI * 0.5, PI * 2.5, wCW, identity())
  strokeGuide(c, circle)
  c.setFontSize(24.0)
  c.setFillColor(rgbf(0.1, 0.1, 0.1))
  discard c.fillTextOnPath(circle, "around the clock. ", tpaMiddle)

  # --- Wave guide with span colors. ---
  caption(c, 40, 748, "wave guide with span colors")
  let wave = waveGuide(60, 800, 900, 26.0, 2.0)
  strokeGuide(c, wave)
  const S = "Sphinx of black quartz, judge my vow"
  let spans = [
    TextSpan(first: 0, last: 5, hasColor: true,
      color: rgbf(0.7, 0.15, 0.15)),
    TextSpan(first: 11, last: 16, hasColor: true,
      color: rgbf(0.1, 0.3, 0.65)),
  ]
  c.setFontSize(24.0)
  c.setFillColor(rgbf(0.1, 0.1, 0.1))
  discard c.fillSpansOnPath(wave, S, spans)

  # --- Short arc: scale-to-fit versus overflow. ---
  caption(c, 40, 896, "short arc: fitted (top) vs overflow (bottom)")
  var arc = Path()
  arc.arc(240, 1060, 120, 1.2 * PI, 1.8 * PI, wCW, identity())
  strokeGuide(c, arc)
  c.setFontSize(22.0)
  c.setFillColor(rgbf(0.1, 0.4, 0.2))
  discard c.fillTextOnPath(arc, "fitted to the arc", tpaStart,
    tpaBaseline, true)
  var arc2 = Path()
  arc2.arc(700, 1060, 120, 1.2 * PI, 1.8 * PI, wCW, identity())
  strokeGuide(c, arc2)
  c.setFillColor(rgbf(0.6, 0.15, 0.15))
  discard c.fillTextOnPath(arc2, "overflowing past the end",
    tpaStart, tpaBaseline, false)

  c.savePng(outDir / "text_curve.png")
  echo "wrote ", outDir / "text_curve.png"

when isMainModule:
  var fontPath = getEnv("TEXT_FONT")
  var outDir = "examples/out"
  if paramCount() > 0:
    fontPath = paramStr(1)
  if paramCount() > 1:
    outDir = paramStr(2)
  if fontPath == "":
    quit "usage: text_curve [font.ttf] [outDir]  (or set TEXT_FONT)"
  main(fontPath, outDir)
