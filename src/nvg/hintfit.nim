## Paint-time grid fitting: opt-in via `-d:nvgHinted`.
##
## Default (flag off) production renders outlines unhinted, like
## merenda/figdraw: harfnim shapes, nvg replays the exact outlines with
## grayscale AA, and only raster tile bounds snap to pixels (the tile
## cache's subpixel bins carry fractional pen phase). Shaping
## (positions, advances, clusters) is never touched.
##
## With `-d:nvgHinted`, `appendLayout` with gridFit routes each glyph
## through harfnim's hinter at its device ppem (`tryHintGlyph` below):
## display sizes (Normal target, >= 20 device px) run the font's own
## TrueType bytecode when present (fpgm once, prep per size, per-glyph
## scratch state); small sizes (Light target) use the vertical-only
## Latin autohinter even for bytecode fonts, since interpreter
## quantization renders crunchy under grayscale AA at those sizes.
## Fonts that disable hinting for the size (prep INSTCTRL / gasp) emit
## raw; fonts without bytecode fall back to the autohinter at all
## sizes.
## Outline analysis, blue zones and edge fitting in 26.6 device pixels
## for the fallback live in harfnim; nvg only places the hinted 26.6
## device points at the shaped pen. Normal target at display sizes
## (>= 20px), Light (vertical-only) below. Rotated/skewed/non-uniform
## transforms fall back to raw.
## The legacy pairing fitter (`fitGlyphPoints`) stays for the synthetic
## split-stem unit only and is not used in production either way.
##
## Units: caller passes user-space points plus the separable device
## mapping `dev = (sx*x + tx, sy*y + ty)`.

import std/math
import std/algorithm
import harfnim
import harfnim/draw
import ./transform

export transform

proc snapFitXform*(xf: Xform): tuple[ok: bool, sx, sy: float64] =
  ## Separable device scale from `xf`, or `ok = false` under rotation
  ## or skew: grid-fitting needs independent axes, anything else
  ## renders raw. Translation cancels in run deltas; only the scale
  ## factors matter for detection.
  if xf[1] == 0.0 and xf[2] == 0.0 and xf[0] != 0.0 and xf[3] != 0.0:
    (true, xf[0], xf[3])
  else:
    (false, 1.0, 1.0)

type
  FitRun = object
    pts*: seq[int]
      ## Op indices forming the run, in contour order.
    pos*: float64
      ## Across-axis device position (representative).
    lo*, hi*: float64
      ## Along-axis device span.
    dirUp*: bool
      ## True when the run travels toward smaller device coords.
    edge*: int
      ## Index of the parent edge, -1 until clustering.

  FitEdge = object
    ## One grid position shared by colinear runs: a stem split by a
    ## crossbar (H) contributes two runs to one edge, so both halves
    ## snap identically. Ports skrifa's run-to-edge clustering.
    pos*: float64
      ## Mean across-axis device position of the members.
    lo*, hi*: float64
      ## Union along-axis span of the members.
    dirUp*: bool
      ## Member run direction (one edge holds one direction).
    members*: seq[int]
      ## Run indices in this edge.
    paired*: int
      ## Index of the paired edge, -1 when unpaired.

  FitFeature = object
    ## Resolved snapped feature on one axis (a paired stem or a single
    ## edge), in device coords. Used to keep minimum gaps between
    ## contours (an i-dot may never touch its stem).
    pts*: seq[int]
      ## Op indices this feature controls.
    a*, b*: float64
      ## Device positions (a <= b; a == b for single edges).
    lo*, hi*: float64
      ## Along-axis span in device px (overlap gate for gap rules).
    span*: float64
      ## Along-axis extent in device px.
    paired*: bool
      ## True when a and b are the two edges of a stem.

proc collectRuns(px, py: openArray[float64], isPt: openArray[bool],
    opKind: openArray[DrawOpKind], order: openArray[int], vertical: bool,
    closed: bool): seq[FitRun] =
  ## Maximal runs of consecutive drawn straight segments along one
  ## axis. A member edge must be emitted by `lineTo`, except the
  ## contour-closing edge of a `closePath` contour (drawn straight by
  ## definition). Curve chords and diagonals never join.
  result = @[]
  # Closed point loop: explicit closing edge when the contour ends
  # with closePath; open pieces simply stop at their last point.
  var loop = newSeq[int](order.len)
  for i in 0 ..< order.len:
    loop[i] = order[i]
  if closed and order.len > 0:
    loop.add(order[0])
  let nEdges = loop.len - 1
  if nEdges <= 0:
    return
  template isMember(k: int): bool =
    ## Edge k is a drawn straight segment: non-wrap edges need a
    ## `lineTo` emitter, the wrap edge needs a closed contour
    ## (`closePath` draws it straight).
    let kk = k
    (kk >= 0 and kk < nEdges and
      (let p = loop[kk]; let q = loop[kk + 1];
        isPt[p] and isPt[q] and
        (opKind[q] == lineTo or (closed and kk == nEdges - 1))))
  template edgeXY(k: int, ex, ey: var float64) =
    ex = px[loop[k + 1]] - px[loop[k]]
    ey = py[loop[k + 1]] - py[loop[k]]
  var i = 0
  while i < nEdges:
    if not isMember(i):
      inc i
      continue
    var ex, ey: float64
    edgeXY(i, ex, ey)
    let straight =
      if vertical: abs(ex) <= 0.5 and abs(ey) > 0.0
      else: abs(ey) <= 0.5 and abs(ex) > 0.0
    if not straight:
      inc i
      continue
    let dirUp =
      if vertical: ey < 0.0
      else: ex < 0.0
    var pts = @[loop[i], loop[i + 1]]
    var across = if vertical: (px[loop[i]] + px[loop[i + 1]]) * 0.5
      else: (py[loop[i]] + py[loop[i + 1]]) * 0.5
    var lo = if vertical: min(py[loop[i]], py[loop[i + 1]])
      else: min(px[loop[i]], px[loop[i + 1]])
    var hi = if vertical: max(py[loop[i]], py[loop[i + 1]])
      else: max(px[loop[i]], px[loop[i + 1]])
    var j = i
    while j + 1 < nEdges and isMember(j + 1):
      var fx, fy: float64
      edgeXY(j + 1, fx, fy)
      if vertical:
        if abs(fx) > 0.5 or (fy < 0.0) != dirUp or fy == 0.0:
          break
        lo = min(lo, min(py[loop[j + 1]], py[loop[j + 2]]))
        hi = max(hi, max(py[loop[j + 1]], py[loop[j + 2]]))
      else:
        if abs(fy) > 0.5 or (fx < 0.0) != dirUp or fx == 0.0:
          break
        lo = min(lo, min(px[loop[j + 1]], px[loop[j + 2]]))
        hi = max(hi, max(px[loop[j + 1]], px[loop[j + 2]]))
      inc j
      pts.add(loop[j + 1])
    # Running across position over the member edges.
    across = 0.0
    for k in i .. j:
      across += (if vertical: (px[loop[k]] + px[loop[k + 1]]) * 0.5
        else: (py[loop[k]] + py[loop[k + 1]]) * 0.5)
    across /= float64(max(1, j - i + 1))
    result.add(FitRun(pts: pts, pos: across, lo: lo, hi: hi,
      dirUp: dirUp, edge: -1))
    i = j + 1

proc clusterEdges(runs: var seq[FitRun]): seq[FitEdge] =
  ## Group same-direction runs whose across positions agree within
  ## half a device px into edges. Split stem halves (H crossbar) land
  ## in one edge and snap together; distinct stems (typically >= 1px
  ## apart) stay separate. Ports skrifa's run-to-edge clustering.
  const edgeDist = 0.5
  result = @[]
  var order = newSeq[int](runs.len)
  for i in 0 ..< runs.len:
    order[i] = i
  # Insertion sort by position (run counts are tiny).
  for i in 1 ..< order.len:
    var j = i
    while j > 0 and runs[order[j]].pos < runs[order[j - 1]].pos:
      swap(order[j], order[j - 1])
      dec j
  for ri in order:
    var placed = false
    for ei in 0 ..< result.len:
      if result[ei].dirUp == runs[ri].dirUp and
          abs(result[ei].pos - runs[ri].pos) < edgeDist:
        result[ei].members.add(ri)
        runs[ri].edge = ei
        # Running mean keeps the edge position representative of all
        # members regardless of discovery order.
        let n = float64(result[ei].members.len)
        result[ei].pos += (runs[ri].pos - result[ei].pos) / n
        result[ei].lo = min(result[ei].lo, runs[ri].lo)
        result[ei].hi = max(result[ei].hi, runs[ri].hi)
        placed = true
        break
    if not placed:
      runs[ri].edge = result.len
      result.add(FitEdge(pos: runs[ri].pos, lo: runs[ri].lo,
        hi: runs[ri].hi, dirUp: runs[ri].dirUp, members: @[ri],
        paired: -1))

proc pairEdges(edges: var seq[FitEdge]) =
  ## Link opposite-direction edges with sufficient span overlap into
  ## stems. Nearest candidate wins; each edge pairs at most once.
  for i in 0 ..< edges.len:
    if edges[i].paired >= 0:
      continue
    var best = -1
    var bestDist = Inf
    for k in 0 ..< edges.len:
      if k == i or edges[k].paired >= 0:
        continue
      if edges[k].dirUp == edges[i].dirUp:
        continue
      let dist = edges[k].pos - edges[i].pos
      if dist <= 0.0:
        continue
      let lo = max(edges[i].lo, edges[k].lo)
      let hi = min(edges[i].hi, edges[k].hi)
      let overlap = hi - lo
      let need = max(1.0, 0.3 * min(edges[i].hi - edges[i].lo,
        edges[k].hi - edges[k].lo))
      if overlap < need:
        continue
      if dist < bestDist:
        bestDist = dist
        best = k
    if best >= 0:
      edges[i].paired = best
      edges[best].paired = i

proc fitAxis(runs: var seq[FitRun], snap: var seq[bool],
    target: var seq[float64],
    toDev: proc(v: float64): float64 {.closure.},
    fromDev: proc(v: float64): float64 {.closure.}): seq[FitFeature] =
  ## Snap one axis with width preservation: paired stem EDGES keep
  ## `max(1, round(width))`, unpaired edges round on their own. All
  ## runs in one edge share the snapped position, so split stems
  ## (H crossbar halves) never kink. Returns the resolved device-space
  ## features so the caller can enforce cross-contour gaps (dot above
  ## stem) afterwards.
  result = @[]
  var edges = clusterEdges(runs)
  pairEdges(edges)
  var done = newSeq[bool](edges.len)
  for i in 0 ..< edges.len:
    if done[i]:
      continue
    done[i] = true
    if edges[i].paired < 0:
      let p = fromDev(round(edges[i].pos))
      var pts: seq[int] = @[]
      for ri in edges[i].members:
        for pi in runs[ri].pts:
          snap[pi] = true
          target[pi] = p
          pts.add(pi)
      result.add(FitFeature(pts: pts, a: round(edges[i].pos),
        b: round(edges[i].pos), lo: edges[i].lo, hi: edges[i].hi,
        span: edges[i].hi - edges[i].lo, paired: false))
    else:
      let q = edges[edges[i].paired]
      done[edges[i].paired] = true
      # The left edge snaps; the right one keeps the rounded pair
      # width so stems never collapse or double (regularization).
      let (l, rr) =
        if edges[i].pos <= q.pos: (edges[i], q) else: (q, edges[i])
      let w = max(1.0, round(rr.pos - l.pos))
      let p0 = fromDev(round(l.pos))
      let p1 = fromDev(round(l.pos) + w)
      var pts: seq[int] = @[]
      for ri in l.members:
        for pi in runs[ri].pts:
          snap[pi] = true
          target[pi] = p0
          pts.add(pi)
      for ri in rr.members:
        for pi in runs[ri].pts:
          snap[pi] = true
          target[pi] = p1
          pts.add(pi)
      result.add(FitFeature(pts: pts, a: round(l.pos),
        b: round(l.pos) + w, lo: min(l.lo, rr.lo),
        hi: max(l.hi, rr.hi),
        span: max(edges[i].hi - edges[i].lo, q.hi - q.lo),
        paired: true))

proc fitGlyphPoints*(ops: openArray[DrawOp], gx, gy, gs: float64,
    sx, sy, tx, ty: float64):
    tuple[pts: seq[tuple[x, y: float64]], fitted: bool] =
  ## Grid-fitted user-space coords for every op endpoint. Returns
  ## `fitted = false` (with raw coords) when nothing qualifies, so
  ## callers take the untouched emission path and output stays
  ## bit-identical to unhinted paint.
  result.pts = newSeq[tuple[x, y: float64]](ops.len)
  var ux = newSeq[float64](ops.len)
  var uy = newSeq[float64](ops.len)
  var isPt = newSeq[bool](ops.len)
  var opKind = newSeq[DrawOpKind](ops.len)
  for i, op in ops:
    opKind[i] = op.kind
    case op.kind
    of moveTo, lineTo:
      ux[i] = gx + float64(op.to.x) * gs
      uy[i] = gy - float64(op.to.y) * gs
      isPt[i] = true
    of quadraticTo:
      ux[i] = gx + float64(op.qTo.x) * gs
      uy[i] = gy - float64(op.qTo.y) * gs
      isPt[i] = true
    of cubicTo:
      ux[i] = gx + float64(op.cTo.x) * gs
      uy[i] = gy - float64(op.cTo.y) * gs
      isPt[i] = true
    of closePath:
      discard
    result.pts[i] = (ux[i], uy[i])
  # Device-space copies drive run detection; contour order visits
  # endpoints in emission order. -2 marks a closePath boundary
  # (closed contour), -1 a moveTo boundary (open piece).
  var px = newSeq[float64](ops.len)
  var py = newSeq[float64](ops.len)
  for i in 0 ..< ops.len:
    px[i] = sx * ux[i] + tx
    py[i] = sy * uy[i] + ty
  var order: seq[int] = @[]
  for i, op in ops:
    case op.kind
    of moveTo:
      if order.len > 0:
        order.add(-1) # open boundary: runs never cross it
      order.add(i)
    of lineTo, quadraticTo, cubicTo:
      order.add(i)
    of closePath:
      order.add(-2) # closed boundary: closing edge is straight
  # Split at boundaries so pairing stays contour-local.
  var snapX = newSeq[bool](ops.len)
  var snapY = newSeq[bool](ops.len)
  var tgtX = ux
  var tgtY = uy
  var segStart = 0
  var allFeat: seq[(FitFeature, int)] = @[]
  var segNo = 0
  template flushSeg(s0, s1: int, closedSeg: bool) =
    if s1 > s0:
      let seg = order[s0 ..< s1]
      var vruns = collectRuns(px, py, isPt, opKind, seg, true,
        closedSeg)
      discard fitAxis(vruns, snapX, tgtX,
        proc(v: float64): float64 = sx * v + tx,
        proc(v: float64): float64 = (v - tx) / sx)
      var hruns = collectRuns(px, py, isPt, opKind, seg, false,
        closedSeg)
      let hfeat = fitAxis(hruns, snapY, tgtY,
        proc(v: float64): float64 = sy * v + ty,
        proc(v: float64): float64 = (v - ty) / sy)
      for f in hfeat:
        allFeat.add((f, segNo))
  for i in 0 .. order.len:
    if i == order.len or order[i] < 0:
      flushSeg(segStart, i, i < order.len and order[i] == -2)
      segStart = i + 1
      inc segNo
  # Cross-contour minimum gap on the vertical axis: an i-dot or accent
  # (small closed feature) may never snap onto its stem (single edge).
  # Tiles and live paint see the same glyph outline, so the gap holds
  # at every pen phase instead of merging on unlucky bins.
  if allFeat.len > 1 and sy != 0.0:
    allFeat.sort(proc(x, y: (FitFeature, int)): int =
      cmp(x[0].a, y[0].a))
    when defined(hintfitDebug):
      for (f, s) in allFeat:
        echo "[fit] seg=", s, " a=", f.a, " b=", f.b, " lo=", f.lo,
          " hi=", f.hi, " paired=", f.paired
    for i in 0 ..< allFeat.len - 1:
      var (f1, s1) = allFeat[i]
      var (f2, s2) = allFeat[i + 1]
      if s1 == s2:
        continue
      # Side-by-side features (H cap line vs an adjacent i-dot) are
      # not stacked: only features overlapping along the text
      # direction can collide across their across-axis gap.
      let ovLo = max(f1.lo, f2.lo)
      let ovHi = min(f1.hi, f2.hi)
      if ovHi - ovLo < 0.5 * min(f1.span, f2.span):
        continue
      let gap = f2.a - f1.b
      if gap < 0.0 or gap >= 1.0:
        continue
      let t1 = f1.b - f1.a
      let t2 = f2.b - f2.a
      # Move the thinner feature away (an i-dot bar next to its much
      # taller stem bar); equal-thickness neighbors (inner/outer
      # contours of bowls, which never come this close) stay put.
      var moveUp = false
      var moveDown = false
      if t1 > 0.0 and t2 > 0.0:
        if t1 < t2:
          moveUp = true
        elif t2 < t1:
          moveDown = true
      elif t2 > 0.0:
        moveUp = true
      elif t1 > 0.0:
        moveDown = true
      if moveUp:
        for pi in f1.pts:
          tgtY[pi] += (gap - 1.0) / sy
        allFeat[i][0].a -= 1.0 - gap
        allFeat[i][0].b -= 1.0 - gap
        result.fitted = true
      elif moveDown:
        for pi in f2.pts:
          tgtY[pi] += (1.0 - gap) / sy
        allFeat[i + 1][0].a += 1.0 - gap
        allFeat[i + 1][0].b += 1.0 - gap
        result.fitted = true
  result.fitted = false
  for i in 0 ..< ops.len:
    if not isPt[i]:
      continue
    var ox = ux[i]
    var oy = uy[i]
    if snapX[i]:
      ox = tgtX[i]
      result.fitted = true
    if snapY[i]:
      oy = tgtY[i]
      result.fitted = true
    result.pts[i] = (ox, oy)

# --- Proper Latin autohinter (harfnim, skrifa port) ---
#
# The pairing fitter above stays for the synthetic unit tests. Production
# paint (`appendLayout` with gridFit) uses this path: harfnim owns the
# outline analysis, blue zones and edge fitting; nvg only places the
# hinted 26.6 device points at the shaped pen. Advances and clusters
# stay exactly harfnim's.

proc hintTargetForSize*(ppemPx: float64): Target =
  ## Display sizes get full Normal hinting on both axes; UI sizes get
  ## Light (vertical only, no stem adjust) so baselines/x-heights sharpen
  ## without distorting small outlines. Takes device pixels (ppem), not
  ## user size, so a 13pt glyph on a 2x backing (26 device px) still gets
  ## full Normal hinting. Paint-only placement always:
  ## advances and pen phase never move, so layout stays bit-identical.
  if ppemPx >= 20.0:
    smoothTarget(smNormal, true, false)
  else:
    smoothTarget(smLight, true, false)

proc tryHintGlyph*(shaper: ShaperFont, gid: uint32, sizePx: float64,
    sx, sy: float64): tuple[ok: bool,
    contours: seq[HintedContour]] =
  ## Hint one glyph at its device ppem. Requires a uniform positive scale
  ## (backing scale); rotation, skew, mirroring and non-uniform scales fall
  ## back to raw emission.
  if sx <= 0.0 or sy <= 0.0:
    return (false, @[])
  if abs(sx - sy) > 1e-9:
    return (false, @[])
  if sizePx <= 0.0:
    return (false, @[])
  let ppem = float32(sizePx * abs(sx))
  if ppem < 4.0:
    return (false, @[])
  let target = hintTargetForSize(float64(ppem))
  # Small device sizes stay smooth: the bytecode interpreter quantizes
  # for monochrome grids and renders crunchy under grayscale AA at
  # these sizes (platform renderers ignore bytecode for small text for
  # the same reason). The interpreter runs only for Normal targets
  # (display sizes); Light sizes use the vertical-only autohinter even
  # when the font carries bytecode. A font that disables hinting for
  # the size (prep INSTCTRL / gasp) still emits raw.
  if not target.isLight():
    let thr = hintGlyphTT(shaper, gid, float64(ppem), target)
    if thr.status == tsOk and thr.contours.len > 0:
      return (true, thr.contours)
    if thr.status == tsOff:
      return (false, @[])
  hintGlyph(shaper, gid, ppem, target)

proc hintedUserOffset*(hx, hy: int32, sx, sy: float64): tuple[dx, dy: float64] =
  ## 26.6 device offsets (y-up) to user offsets (y-down).
  (float64(hx) / 64.0 / sx, -float64(hy) / 64.0 / sy)
