## Envelope text warps (arc, wave, bulge and friends).
##
## Warps deform captured glyph outlines, not placements: lay text out
## straight, capture it (`TextOutlines`), map every point through
## `warpPoint` in normalized bounds space, keep the color groups. The
## result paints through the normal fill/stroke backends, so
## CPU/Metal/JIT apply unchanged. Glyph advances are irrelevant
## post-capture; bounds recompute from the warped geometry. Image
## boxes have no vector form and are skipped by the canvas warp
## conveniences (their capture rect is left unwarped out of the
## picture: skipped, documented). All knobs at zero return the input
## bit-identically (early-out, not arithmetic luck).

import std/math
import ./types
import ./path
import ./textpath

export types
export textpath

type
  TextWarpKind* = enum
    twArc
      ## Symmetric middle sag (parabola, `+bend` sags down in y-down).
    twArcUpper
      ## Upper edge arches, lower edge stays (effect fades with depth).
    twArcLower
      ## Lower edge arches, upper edge stays.
    twArch
      ## Middle rises (rainbow `∩`, `+bend` rises up in y-down).
    twBulge
      ## Middle swells vertically, edges stay.
    twShellUpper
      ## Lower edge bellies down in the middle, top stays.
    twShellLower
      ## Upper edge bellies up in the middle, bottom stays.
    twFlag
      ## Wave with amplitude growing along the text.
    twWave
      ## Uniform sine wave across the text.
    twFish
      ## Diagonal S (asymmetric middle shear).
    twRise
      ## Diagonal ramp (text climbs with `+bend` in y-down).
    twFisheye
      ## Separable center magnification (pincushion when negative).

  TextWarpOrient* = enum
    twoHorizontal
      ## The long axis is horizontal (normal left-to-right text).
    twoVertical
      ## The long axis is vertical (the envelope reads top-to-bottom).

  TextWarpOpts* = object
    ## `bend` is the master amount in `[-1, 1]` (negative mirrors);
    ## `horizontal` shears along the long axis, `vertical` scales the
    ## short axis about its center; `orientation` picks the long axis.
    kind*: TextWarpKind
    bend*: float64 = 0.0
    horizontal*: float64 = 0.0
    vertical*: float64 = 0.0
    orientation*: TextWarpOrient = twoHorizontal

proc warpPoint*(kind: TextWarpKind, u, v: float64,
    o: TextWarpOpts, aspect = 1.0): tuple[u, v: float64] =
  ## Map normalized `(u, v)` (`u` along the long axis, `v` across, both
  ## nominally in `[0, 1]` but unboundedly evaluable) through the warp.
  ## All-zero knobs return the input exactly (early-out). Otherwise the
  ## kind shape scales with `bend`, then the `horizontal` shear and the
  ## `vertical` center-scale apply kind-independently. `aspect` is the
  ## long/short axis ratio: it keeps the shear aspect-independent, so
  ## `horizontal` reads as a slant angle (`atan`) on any text length
  ## instead of growing with the width.
  if o.bend == 0.0 and o.horizontal == 0.0 and o.vertical == 0.0:
    return (u, v)
  let b = o.bend
  var u1 = u
  var v1 = v
  case kind
  of twArc:
    v1 = v + b * 4.0 * u * (1.0 - u)
  of twArcUpper:
    v1 = v + b * (1.0 - v) * 4.0 * u * (1.0 - u)
  of twArcLower:
    v1 = v + b * v * 4.0 * u * (1.0 - u)
  of twArch:
    v1 = v - b * sin(PI * u)
  of twBulge:
    v1 = 0.5 + (v - 0.5) * (1.0 + b * sin(PI * u))
  of twShellUpper:
    v1 = v + b * sin(PI * u) * v
  of twShellLower:
    v1 = v - b * sin(PI * u) * (1.0 - v)
  of twFlag:
    v1 = v + b * u * sin(2.0 * PI * u)
  of twWave:
    v1 = v + b * 0.25 * sin(2.0 * PI * u)
  of twFish:
    v1 = v + b * sin(PI * u) * (u - 0.5)
  of twRise:
    v1 = v - b * u
  of twFisheye:
    u1 = 0.5 + (u - 0.5) * (1.0 + b * 0.5 * cos(PI * (u - 0.5)))
    v1 = 0.5 + (v - 0.5) * (1.0 + b * 0.5 * cos(PI * (v - 0.5)))
  let u2 = u1 + o.horizontal * (v1 - 0.5) / max(aspect, 1e-9)
  let v2 = 0.5 + (v1 - 0.5) * (1.0 + o.vertical)
  (u2, v2)

proc warpXY*(o: TextWarpOpts, bounds: Rect, x, y: float64):
    tuple[x, y: float64] =
  ## Map one user-space point through the warp over `bounds`.
  ## Degenerate bounds map to the input. `twoVertical` swaps the axes
  ## (long axis = height) and swaps back after.
  if bounds.w <= 0.0 or bounds.h <= 0.0:
    return (x, y)
  if o.orientation == twoHorizontal:
    let u = (x - bounds.x) / bounds.w
    let v = (y - bounds.y) / bounds.h
    let w = warpPoint(o.kind, u, v, o, bounds.w / bounds.h)
    (bounds.x + w.u * bounds.w, bounds.y + w.v * bounds.h)
  else:
    let u = (y - bounds.y) / bounds.h
    let v = (x - bounds.x) / bounds.w
    let w = warpPoint(o.kind, u, v, o, bounds.h / bounds.w)
    (bounds.x + w.v * bounds.w, bounds.y + w.u * bounds.h)

proc warpedOutlines*(o: TextOutlines, opts: TextWarpOpts): TextOutlines =
  ## Warp every captured point over `o.bounds`, preserving groups,
  ## advance and anchor; bounds recompute from the warped geometry.
  ## All-zero knobs return `o` unchanged (same commands, same bounds).
  if opts.bend == 0.0 and opts.horizontal == 0.0 and
      opts.vertical == 0.0:
    return o
  result = TextOutlines(path: Path(), groups: o.groups,
    advance: o.advance, x: o.x, y: o.y, bounds: o.bounds)
  if o.bounds.w <= 0.0 or o.bounds.h <= 0.0:
    return result
  for cmd in o.path.commands:
    case cmd.kind
    of pcMoveTo:
      let q = warpXY(opts, o.bounds, cmd.p.x, cmd.p.y)
      result.path.commands.add(Command(kind: pcMoveTo, p: pt(q.x, q.y)))
    of pcLineTo:
      let q = warpXY(opts, o.bounds, cmd.p.x, cmd.p.y)
      result.path.commands.add(Command(kind: pcLineTo, p: pt(q.x, q.y)))
    of pcCubicTo:
      let a = warpXY(opts, o.bounds, cmd.c1.x, cmd.c1.y)
      let b = warpXY(opts, o.bounds, cmd.c2.x, cmd.c2.y)
      let q = warpXY(opts, o.bounds, cmd.p2.x, cmd.p2.y)
      result.path.commands.add(Command(kind: pcCubicTo,
        c1: pt(a.x, a.y), c2: pt(b.x, b.y), p2: pt(q.x, q.y)))
    of pcClose:
      result.path.commands.add(Command(kind: pcClose))
    of pcWinding:
      result.path.commands.add(Command(kind: pcWinding,
        winding: cmd.winding))
  if result.path.commands.len > 0:
    let b = pathBounds(result.path.commands)
    if b.found:
      result.bounds = rect(b.x0, b.y0, b.x1 - b.x0, b.y1 - b.y0)
