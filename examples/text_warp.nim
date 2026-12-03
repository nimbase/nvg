## Envelope text warps: all twelve kinds plus knobs.
##
## Shows a reference straight row, the full kind gallery at a fixed
## bend, a bend sweep, the secondary shear/scale knobs, and the
## vertical orientation. Warped bounds are stroked so the envelope
## reads directly.
##
## Run with a bold face for the full effect:
##   nim c -r examples/text_warp.nim -- /path/to/bold.ttf [outDir]
## The font path can also come from the TEXT_FONT environment variable.

import std/os
import nvg

const Kinds = [twArc, twArcUpper, twArcLower, twArch, twBulge,
  twShellUpper, twShellLower, twFlag, twWave, twFish, twRise, twFisheye]
const KindNames = ["arc", "arc upper", "arc lower", "arch", "bulge",
  "shell upper", "shell lower", "flag", "wave", "fish", "rise",
  "fisheye"]

proc caption(c: Canvas, x, y: float64, s: string) =
  c.save()
  c.setFontSize(14.0)
  c.setTextAlign(thaLeft, tvaBaseline)
  c.setLetterSpacing(0.0)
  c.setLineHeight(1.2)
  c.setFillColor(rgbf(0.4, 0.4, 0.4))
  discard c.fillText(x, y, s)
  c.restore()

proc warpedRow(c: Canvas, x, y: float64, s: string, font: TextFont,
    size: float64, warp: TextWarpOpts) =
  ## Warped fill plus its bounds frame.
  discard c.fillWarpedText(font, size, x, y, s, warp)
  let o = c.warpedTextOutlines(font, size, x, y, s, warp)
  let b = o.bounds
  c.save()
  c.beginPath()
  c.rect(b.x, b.y, b.w, b.h)
  c.setStrokeColor(rgbaf(0.25, 0.45, 0.9, 0.8))
  c.setStrokeWidth(1.0)
  c.stroke()
  c.restore()

proc main(fontPath, outDir: string) =
  createDir(outDir)
  let c = newCanvas(960, 1560)
  c.clear(rgb(255, 255, 255))
  let id = c.createFont("demo", fontPath)
  if id == 0:
    quit "cannot load font: " & fontPath
  c.setFontFace("demo")
  let font = loadFontFile(fontPath)
  c.setFillColor(rgbf(0.1, 0.1, 0.1))

  # --- Reference: the same string straight. ---
  caption(c, 40, 34, "straight reference")
  c.setFontSize(30.0)
  discard c.fillText(40, 76, "PACK MY BOX")

  # --- Kind gallery, two columns. ---
  caption(c, 40, 124, "kind gallery (bend 0.45)")
  const colX = [40.0, 500.0]
  for i, k in Kinds:
    let col = i mod 2
    let row = i div 2
    let x = colX[col]
    let y = 170.0 + float64(row) * 120.0
    caption(c, x, y, KindNames[i])
    warpedRow(c, x, y + 44, "PACK MY BOX", font, 30.0,
      TextWarpOpts(kind: k, bend: 0.45))

  # --- Bend sweep on arc. ---
  let sweepY = 170.0 + 6.0 * 120.0 + 30.0
  caption(c, 40, sweepY, "arc bend sweep (-0.6 .. 0.6)")
  const bends = [-0.6, -0.3, 0.0, 0.3, 0.6]
  for i, b in bends:
    let x = 40.0 + float64(i) * 180.0
    caption(c, x, sweepY + 24, "bend " & $b)
    warpedRow(c, x, sweepY + 68, "AG", font, 34.0,
      TextWarpOpts(kind: twArc, bend: b))

  # --- Knobs: horizontal shear, vertical scale, vertical axis. ---
  let knobY = sweepY + 190.0
  caption(c, 40, knobY,
    "knobs: shear, vertical scale, vertical orientation")
  warpedRow(c, 40, knobY + 44, "PACK MY BOX", font, 30.0,
    TextWarpOpts(kind: twWave, bend: 0.4, horizontal: 0.6))
  caption(c, 40, knobY + 98, "wave + shear 0.6 (slant angle)")
  warpedRow(c, 500, knobY + 44, "PACK MY BOX", font, 30.0,
    TextWarpOpts(kind: twWave, bend: 0.4, vertical: 0.6))
  caption(c, 500, knobY + 98, "wave + vertical 0.6")
  caption(c, 40, knobY + 190.0, "wave, vertical orientation (tall box)")
  let vpara = "PACK MY BOX WITH FIVE DOZEN LIQUOR JUGS. " &
    "HOW VEXINGLY QUICK DAFT ZEBRAS JUMP!"
  let vo = TextBoxOpts(maxW: 220.0)
  const vw = TextWarpOpts(kind: twWave, bend: 0.5,
    orientation: twoVertical)
  discard c.fillWarpedSpanBox(font, 22.0, 40, knobY + 234, vpara, [],
    vo, vw)
  let vout = c.warpedSpanBoxOutlines(font, 22.0, 40, knobY + 234,
    vpara, [], vo, vw)
  c.save()
  c.beginPath()
  c.rect(vout.bounds.x, vout.bounds.y, vout.bounds.w, vout.bounds.h)
  c.setStrokeColor(rgbaf(0.25, 0.45, 0.9, 0.8))
  c.setStrokeWidth(1.0)
  c.stroke()
  c.restore()

  c.savePng(outDir / "text_warp.png")
  echo "wrote ", outDir / "text_warp.png"

when isMainModule:
  var fontPath = getEnv("TEXT_FONT")
  var outDir = "examples/out"
  if paramCount() > 0:
    fontPath = paramStr(1)
  if paramCount() > 1:
    outDir = paramStr(2)
  if fontPath == "":
    quit "usage: text_warp [font.ttf] [outDir]  (or set TEXT_FONT)"
  main(fontPath, outDir)
