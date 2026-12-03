## Text on a path: rigid per-glyph placement along flattened guides.
##
## Shaping stays authoritative: the line is shaped straight (advances
## intact), then each glyph origin walks the guide by pen distance via
## `pointAtLen`/`tangentAtLen` and rotates to the tangent. Glyph bodies
## never shear (warps live in `textwarp`, not here). The guide is a
## flattened `Path` in user space (flattened with its baked verb
## transforms); build it under the drawing transform, like paints.
## Output feeds the normal fill/stroke backends, so CPU/Metal/JIT apply
## unchanged. Single-line input only; image boxes, span backgrounds
## and decor rules are skipped on paths (documented in the canvas
## procs).

import std/math
import ./types
import ./transform
import ./path
import ./pathmeasure
import ./text
import ./textpath
import harfnim

export types
export pathmeasure

type
  TextPathAlign* = enum
    tpaBaseline
      ## Glyph origin rides the guide (zero normal offset).
    tpaCenter
      ## Glyph ink center rides the guide (per-glyph ink box;
      ## inkless glyphs use the line band center).
    tpaAscender
      ## Ascender line rides the guide, the body hangs below it
      ## (inside). Ascender is the `-0.8` line-band edge.
    tpaDescender
      ## Descender line rides the guide, the body sits above it
      ## (outside). Descender is the `+0.2` line-band edge.

  TextPathAnchor* = enum
    tpaStart
      ## Pen zero at guide distance zero.
    tpaMiddle
      ## The advance centers on the guide length.
    tpaEnd
      ## The advance ends at the guide length.

proc guideFrame*(polys: seq[SubPoly], d: float64):
    tuple[pos: Pt, angle: float64] =
  ## Placement frame at absolute distance `d`: the guide point and the
  ## tangent angle (`atan2`, y-down). Out-of-range distances
  ## extrapolate along the end tangents; empty or degenerate guides
  ## yield the origin with angle zero.
  let total = polyLength(polys)
  if total <= 0.0:
    return (pt(0, 0), 0.0)
  let c = clamp(d, 0.0, total)
  let p = pointAtLen(polys, c)
  var t = tangentAtLen(polys, c)
  if abs(t.x) < 1e-12 and abs(t.y) < 1e-12:
    t = pt(1, 0)
  if d < 0.0:
    let p0 = pointAtLen(polys, 0.0)
    var t0 = tangentAtLen(polys, 0.0)
    if abs(t0.x) < 1e-12 and abs(t0.y) < 1e-12:
      t0 = pt(1, 0)
    return (pt(p0.x + t0.x * d, p0.y + t0.y * d), arctan2(t0.y, t0.x))
  if d > total:
    var te = tangentAtLen(polys, total)
    if abs(te.x) < 1e-12 and abs(te.y) < 1e-12:
      te = pt(1, 0)
    return (pt(p.x + te.x * (d - total), p.y + te.y * (d - total)),
      arctan2(te.y, te.x))
  (p, arctan2(t.y, t.x))

proc normalShift*(g: PlacedGlyph, ms: float64,
    align: TextPathAlign): float64 =
  ## Glyph-frame y offset placing `align` on the guide (`t` in the
  ## placement math: glyph y-down, added to the shaped `g.y`).
  case align
  of tpaBaseline:
    0.0
  of tpaCenter:
    if g.hasInk:
      -(g.y0 + g.y1) * 0.5
    else:
      ms * 0.3
  of tpaAscender:
    ms * 0.8
  of tpaDescender:
    -ms * 0.2

proc pathPlacements*(line: ShapedLine, ms: float64,
    polys: seq[SubPoly], anchor = tpaStart, align = tpaBaseline,
    scaleToFit = false): seq[tuple[pos: Pt, angle: float64]] =
  ## One frame per glyph in `line` (order-preserving): distance
  ## `start + g.x * k` mapped through `guideFrame`, shifted along the
  ## rotated glyph-up axis by `g.y + normalShift`. `k` scales the pen
  ## when `scaleToFit` (glyph bodies keep their size, spacing absorbs
  ## the fit). Empty guides yield no frames (callers draw nothing).
  result = @[]
  if polyLength(polys) <= 0.0:
    return
  let total = polyLength(polys)
  let k = if scaleToFit and line.advance > 0.0: total / line.advance
    else: 1.0
  let start = case anchor
    of tpaStart: 0.0
    of tpaMiddle: (total - line.advance * k) * 0.5
    of tpaEnd: total - line.advance * k
  for g in line.glyphs:
    let fr = guideFrame(polys, start + g.x * k)
    let t = g.y + normalShift(g, ms, align)
    let sa = sin(fr.angle)
    let ca = cos(fr.angle)
    result.add((pt(fr.pos.x - sa * t, fr.pos.y + ca * t), fr.angle))

proc appendSpanOnPath*(p: var Path, xf: Xform, lay: TextLayout,
    polys: seq[SubPoly], anchor: TextPathAnchor, align: TextPathAlign,
    wantColor: bool, color: Color, scaleToFit = false) =
  ## Like `appendLayoutSpan` but each glyph rides the guide (see
  ## `pathPlacements`): the outline verbs emit under
  ## `xf * translate(pos) * rotate(angle)` at the glyph-local origin
  ## (the pen distance is baked into the placement). Single line only:
  ## anything but one line emits nothing. Inline boxes never emit
  ## here (see `appendBoxesOnPath`); outlines render unhinted.
  if lay.lines.len != 1:
    return
  let line = lay.lines[0]
  if line.glyphs.len == 0:
    return
  if polyLength(polys) <= 0.0:
    return
  let ms = lay.lineMaxSize(0)
  let frames = pathPlacements(line, ms, polys, anchor, align,
    scaleToFit)
  for i, g in line.glyphs:
    if g.boxKind != sbkNone:
      continue
    if g.hasColor != wantColor:
      continue
    if wantColor and not sameColor(g.color, color):
      continue
    let gf = if g.font != nil: g.font else: lay.font
    if gf == nil:
      continue
    var sf = gf.shaper
    let gs = (if g.size > 0.0: g.size else: lay.sizePx) / gf.upem
    let xfG = multiply(xf, multiply(translate(frames[i].pos.x,
      frames[i].pos.y), rotate(frames[i].angle)))
    var ops: seq[DrawOp] = @[]
    if not sf.drawGlyph(newGlyphId(g.gid),
        proc(op: DrawOp) = ops.add(op)):
      continue
    for op in ops:
      case op.kind
      of moveTo:
        p.moveTo(float64(op.to.x) * gs, -float64(op.to.y) * gs, xfG)
      of lineTo:
        p.lineTo(float64(op.to.x) * gs, -float64(op.to.y) * gs, xfG)
      of quadraticTo:
        p.quadTo(float64(op.qCtrl.x) * gs, -float64(op.qCtrl.y) * gs,
          float64(op.qTo.x) * gs, -float64(op.qTo.y) * gs, xfG)
      of cubicTo:
        p.bezierTo(float64(op.c1.x) * gs, -float64(op.c1.y) * gs,
          float64(op.c2.x) * gs, -float64(op.c2.y) * gs,
          float64(op.cTo.x) * gs, -float64(op.cTo.y) * gs, xfG)
      of closePath:
        p.closePath()

proc appendBoxesOnPath*(p: var Path, xf: Xform, lay: TextLayout,
    polys: seq[SubPoly], anchor: TextPathAnchor, align: TextPathAlign,
    wantColor: bool, color: Color, scaleToFit = false) =
  ## Vector path-boxes replayed rigidly on the guide (same frames as
  ## glyphs, box-local origin at the placed offset). Image boxes have
  ## no rigid vector form and are skipped.
  if lay.lines.len != 1:
    return
  let line = lay.lines[0]
  if line.glyphs.len == 0:
    return
  if polyLength(polys) <= 0.0:
    return
  let ms = lay.lineMaxSize(0)
  let frames = pathPlacements(line, ms, polys, anchor, align,
    scaleToFit)
  for i, g in line.glyphs:
    if g.boxKind != sbkPath:
      continue
    if g.hasColor != wantColor:
      continue
    if wantColor and not sameColor(g.color, color):
      continue
    let xfG = multiply(xf, multiply(translate(frames[i].pos.x,
      frames[i].pos.y), rotate(frames[i].angle)))
    for cmd in g.boxPath.commands:
      case cmd.kind
      of pcMoveTo:
        p.moveTo(cmd.p.x, cmd.p.y, xfG)
      of pcLineTo:
        p.lineTo(cmd.p.x, cmd.p.y, xfG)
      of pcCubicTo:
        p.bezierTo(cmd.c1.x, cmd.c1.y, cmd.c2.x, cmd.c2.y,
          cmd.p2.x, cmd.p2.y, xfG)
      of pcClose:
        p.closePath()
      of pcWinding:
        p.appendWinding(cmd.winding)

proc onPathBounds*(lay: TextLayout, polys: seq[SubPoly],
    anchor = tpaStart, align = tpaBaseline,
    scaleToFit = false): Rect =
  ## Union of rotated glyph ink boxes on the guide (guide user space).
  ## Each glyph contributes its ink rect relative to its frame origin,
  ## rotated by the frame angle. Empty without ink or without a guide.
  var found = false
  var x0, y0, x1, y1 = 0.0
  template eat(px, py: float64) =
    if not found:
      x0 = px
      y0 = py
      x1 = px
      y1 = py
      found = true
    else:
      x0 = min(x0, px)
      y0 = min(y0, py)
      x1 = max(x1, px)
      y1 = max(y1, py)
  if lay.lines.len != 1 or polyLength(polys) <= 0.0:
    return rect(0, 0, 0, 0)
  let line = lay.lines[0]
  let ms = lay.lineMaxSize(0)
  let frames = pathPlacements(line, ms, polys, anchor, align,
    scaleToFit)
  for i, g in line.glyphs:
    if not g.hasInk:
      continue
    # Corners relative to the emission origin (the frame already
    # carries `g.y` plus the align shift, so corners use the bare
    # shaped origin here, not the shifted one).
    let ca = cos(frames[i].angle)
    let sa = sin(frames[i].angle)
    for (dx, dy) in [(g.x0 - g.x, g.y0 - g.y), (g.x1 - g.x, g.y0 - g.y),
        (g.x0 - g.x, g.y1 - g.y), (g.x1 - g.x, g.y1 - g.y)]:
      eat(frames[i].pos.x + dx * ca - dy * sa,
        frames[i].pos.y + dx * sa + dy * ca)
  if not found:
    return rect(0, 0, 0, 0)
  rect(x0, y0, x1 - x0, y1 - y0)

proc captureOutlinesOnPath*(lay: TextLayout, polys: seq[SubPoly],
    anchor = tpaStart, align = tpaBaseline, xf = identity(),
    scaleToFit = false): TextOutlines =
  ## Capture one line on the guide as outlines (same placement as the
  ## canvas on-path paint path). Groups follow paint order: uncolored,
  ## then colors in first-seen order. The anchor is the guide start
  ## point (guide user space); bounds come from the captured geometry.
  result = TextOutlines(path: Path())
  if lay.lines.len != 1:
    result.bounds = rect(0, 0, 0, 0)
    return
  if polyLength(polys) <= 0.0:
    result.bounds = rect(0, 0, 0, 0)
    return
  let start = guideFrame(polys, 0.0).pos
  result.x = start.x
  result.y = start.y
  var cols: seq[Color] = @[]
  for g in lay.lines[0].glyphs:
    if g.hasColor:
      var seen = false
      for col in cols:
        if sameColor(col, g.color):
          seen = true
          break
      if not seen:
        cols.add(g.color)
  template emitGroup(wantColor: bool, col: Color) =
    let first = result.path.commands.len
    result.path.appendSpanOnPath(xf, lay, polys, anchor, align,
      wantColor, col, scaleToFit)
    result.path.appendBoxesOnPath(xf, lay, polys, anchor, align,
      wantColor, col, scaleToFit)
    let last = result.path.commands.len
    if last > first:
      result.groups.add(OutlineGroup(color: col, hasColor: wantColor,
        first: first, last: last))
  emitGroup(false, rgbf(0, 0, 0))
  for col in cols:
    emitGroup(true, col)
  var adv = 0.0
  for line in lay.lines:
    adv = max(adv, line.advance)
  result.advance = adv
  if result.path.commands.len > 0:
    let b = pathBounds(result.path.commands)
    if b.found:
      result.bounds = rect(b.x0, b.y0, b.x1 - b.x0, b.y1 - b.y0)
    else:
      result.bounds = rect(start.x, start.y, 0, 0)
  else:
    result.bounds = rect(start.x, start.y, 0, 0)
