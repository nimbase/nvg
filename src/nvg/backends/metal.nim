## Metal GPU backend (M0-M6): compute-shader fills and composites.
##
## Local-test path only. A `MetalCtx` owns a Shared `MTLBuffer` of
## `w*h` straight RGBA8 bytes in `Surface` layout (row-major, top-down).
## Paint/composite kernels run over the buffer; `readback` copies it to
## CPU for comparison against the scalar oracle. Paints assume an
## identity map for now (map support later).
##
## Layout rule for new kernels: MSL follows C++ alignment, so every
## `float4` member sits at a 16-byte offset and every `float2`/`uint2`
## at an 8-byte offset; the Nim mirror struct must place fields at the
## same offsets (the `sizeof` asserts catch size but NOT field drift, so
## keep explicit `_pad` members — see `BoxP`/`PatP`). A misaligned
## `float4` silently reads zeros (M6 lesson).

when defined(macosx):
  {.compile: "metal_bridge.m".}
  {.passL: "-framework Metal -framework Foundation".}

import ../types
import ../images
import ../paint
import ../surface

type
  MetalCtx* = ref MetalCtxObj
  MetalCtxObj* = object
    p: pointer
    w*, h*: int

when defined(macosx):
  # Forward declaration: the `=destroy` hook below must be bound before
  # the first `MetalCtx` construction (`newMetalCtx`); the remaining
  # bridge imports live with the other `nvgmtl_*` declarations.
  proc nvgmtl_destroy(p: pointer) {.importc.}

proc `=destroy`*(ctx: var MetalCtxObj) =
  ## GC fallback: free device resources when the last reference drops
  ## without an explicit `close`. Same nil-guarded path, so an
  ## already-closed context is a no-op here.
  when defined(macosx):
    if ctx.p != nil:
      nvgmtl_destroy(ctx.p)
      ctx.p = nil

const
  MSlotSolid* = 0
  MSlotLinear* = 1
  MSlotSolidOver* = 2
  MSlotRadial* = 3
  MSlotBox* = 4
  MSlotBlend* = 5
  MSlotPattern* = 6
  MSlotBlurH* = 7
  MSlotBlurV* = 8
  MSlotPatternBilinear* = 9
  MSlotShade* = 10
  MSlotShadeMulti* = 11
  MSlotUnsharp* = 12
  MSlotMosaic* = 13
  MSlotNoiseMono* = 14
  MSlotNoiseColor* = 15
  MSlotRipple* = 16
  MSlotSwirl* = 17
  MSlotTurb* = 18
  MSlotWarp* = 19
  MSlotMotion* = 20
  MSlotMaskAlpha* = 21
  MSlotMaskLuma* = 22
  MSlotMaskInvert* = 23
  MSlotMaskCombine* = 24
  MSlotBlitMasked* = 25
  MSlotCompositeOver* = 26

const solidMsl = staticRead("metal_shaders/solid.metal")

const linearMsl = staticRead("metal_shaders/linear.metal")

const solidOverMsl = staticRead("metal_shaders/solidover.metal")

const radialMsl = staticRead("metal_shaders/radial.metal")

const boxMsl = staticRead("metal_shaders/box.metal")

type LinearParams* = object
  ## Must match MSL `LinP` layout: s, e, c0, c1 (48 bytes).
  sx*, sy*, ex*, ey*: cfloat
  c0*: array[4, cfloat]
  c1*: array[4, cfloat]

type RadialParams* = object
  ## Must match MSL `RadP` layout: c, r, c0, c1 (48 bytes).
  cx*, cy*, inr*, outr*: cfloat
  c0*: array[4, cfloat]
  c1*: array[4, cfloat]

type BoxParams* = object
  ## Must match MSL `BoxP` layout: c, e, rf, _pad, c0, c1 (64 bytes).
  cx*, cy*, ex*, ey*: cfloat
  radius*, feather*: cfloat
  pad*: array[2, cfloat]
  c0*: array[4, cfloat]
  c1*: array[4, cfloat]

const blendMsl = staticRead("metal_shaders/blend.metal")

const shadeMsl = staticRead("metal_shaders/shade.metal")

const
  ShadeSolid* = 0
  ShadeLinear* = 1
  ShadeRadial* = 2
  ShadeBox* = 3
  ShadePattern* = 4

const MaxShadeStops* = 8

const shadeMultiMsl = staticRead("metal_shaders/shade_multi.metal")

type BlendParams* = object
  ## Must match MSL `BlendP` layout: col, op, cov (24 bytes).
  col*: array[4, cfloat]
  op*: cuint
  cov*: cfloat

type ShadeJob* = object
  ## Must match MSL `ShadeU` layout: kind, op, alpha, pad, w0..w3,
  ## mapA/B/T (104 bytes). `mapA/B/T` pack the paint device-to-user
  ## map: q.x = dot(mapA,pc)+mapT.x, q.y = dot(mapB,pc)+mapT.y.
  kind*: cuint
  op*: cuint
  alpha*: cfloat
  pad*: cfloat
  w*: array[16, cfloat]
  mapA*: array[2, cfloat]
  mapB*: array[2, cfloat]
  mapT*: array[2, cfloat]

type MultiParams* = object
  ## Must match MSL `MultiP` layout: kind, alpha, g0..g2, nstops,
  ## pos, op, _mpad, col, mapA/B/T (232 bytes). `op` ordinals mirror
  ## `CompOp` like `shadeOver`; `pos`/`col` carry the normalized stops.
  kind*: cuint
  alpha*: cfloat
  g0*: array[2, cfloat]
  g1*: array[2, cfloat]
  g2*: array[2, cfloat]
  nstops*: cuint
  pos*: array[8, cfloat]
  op*: cuint
  pad*: array[2, cfloat]
  col*: array[8, array[4, cfloat]]
  mapA*: array[2, cfloat]
  mapB*: array[2, cfloat]
  mapT*: array[2, cfloat]

const patternMsl = staticRead("metal_shaders/pattern.metal")

type PatternParams* = object
  ## Must match MSL `PatP` layout: o, e, tint (16-aligned), ang, pad,
  ## img, flags (52 bytes used; MSL pads the struct to 64).
  ox*, oy*, ex*, ey*: cfloat
  tint*: array[4, cfloat]
  angle*: cfloat
  pad*: cfloat
  imgW*, imgH*: cuint
  flags*: cuint

const blurMsl = staticRead("metal_shaders/blur.metal")

type BlurParams* = object
  ## Must match MSL `BlurP` layout (4 bytes).
  radius*: cint

const fxMsl = staticRead("metal_shaders/fx.metal")

type MosParams* = object
  ## Must match MSL `MosP` layout (4 bytes).
  cell*: cint

type SharpParams* = object
  ## Must match MSL `SharpP` layout (4 bytes).
  amount*: cfloat

const grainMsl = staticRead("metal_shaders/grain.metal")

type NoiseParams* = object
  ## Must match MSL `NoiseP` layout (12 bytes).
  amp*: cint
  seed*: cuint
  mode*: cint

const warpMsl = staticRead("metal_shaders/warp.metal")

type RippleParams* = object
  ## Must match MSL `RippleP` layout (16 bytes).
  amp*: cfloat
  period*: cfloat
  phase*: cfloat
  pad*: cfloat

type SwirlParams* = object
  ## Must match MSL `SwirlP` layout (16 bytes).
  cx*: cfloat
  cy*: cfloat
  radius*: cfloat
  angle*: cfloat

type TurbParams* = object
  ## Must match MSL `TurbP` layout (16 bytes).
  freq*: cfloat
  oct*: cint
  seed*: cuint
  pad*: cint

type WarpParams* = object
  ## Must match MSL `WarpP` layout (16 bytes).
  freq*: cfloat
  amp*: cfloat
  oct*: cint
  seed*: cuint

type MotionParams* = object
  ## Must match MSL `MotionP` layout (16 bytes).
  degrees*: cfloat
  length*: cfloat
  taps*: cint
  pad*: cint

const patternBilinearMsl = staticRead("metal_shaders/pattern_bilinear.metal")

const masksMsl = staticRead("metal_shaders/masks.metal")

type MaskCombParams* = object
  ## Must match MSL `MaskCombP` layout: op (4 bytes). Ordinals mirror
  ## `MaskOp` (`mAdd` = 0 .. `mDifference` = 3); other values fall
  ## into the difference arm, so the Nim wrapper rejects them first.
  op*: cuint

type BlitParams* = object
  ## Must match MSL `BlitP` layout: dx, dy, op, pad (16 bytes).
  ## `op` ordinals mirror `CompOp` (`coSourceOver` = 0 ..), same
  ## passthrough as `compBlend`, so new appended ops work unchanged.
  dx*, dy*: cint
  op*: cuint
  pad*: cuint

static:
  doAssert sizeof(LinearParams) == 48
  doAssert sizeof(RadialParams) == 48
  doAssert sizeof(BoxParams) == 64
  doAssert sizeof(BlendParams) == 24
  doAssert sizeof(ShadeJob) == 104
  doAssert sizeof(MultiParams) == 232
  doAssert sizeof(PatternParams) == 52
  doAssert sizeof(BlurParams) == 4
  doAssert sizeof(MosParams) == 4
  doAssert sizeof(SharpParams) == 4
  doAssert sizeof(NoiseParams) == 12
  doAssert sizeof(RippleParams) == 16
  doAssert sizeof(SwirlParams) == 16
  doAssert sizeof(TurbParams) == 16
  doAssert sizeof(WarpParams) == 16
  doAssert sizeof(MotionParams) == 16
  doAssert sizeof(MaskCombParams) == 4
  doAssert sizeof(BlitParams) == 16

when defined(macosx):
  proc nvgmtl_device_count(): cint {.importc.}
  proc nvgmtl_create(w, h: cint): pointer {.importc.}
  # `nvgmtl_destroy` is forward-declared up top (the `=destroy` hook
  # must bind before the first construction).
  proc nvgmtl_build(p: pointer, slot: cint, src: cstring,
      srclen: cint, name: cstring, namelen: cint): cint {.importc.}
  proc nvgmtl_fill(p: pointer, slot: cint, params: pointer,
      paramslen: cint) {.importc.}
  proc nvgmtl_fill_async(p: pointer, slot: cint, params: pointer,
      paramslen: cint) {.importc.}
  proc nvgmtl_fill_async_at(p: pointer, slot: cint, params: pointer,
      paramslen, x, y, rw, rh: cint) {.importc.}
  proc nvgmtl_sync(p: pointer) {.importc.}
  proc nvgmtl_upload(p: pointer, slot: cint,
      src: ptr uint8) {.importc.}
  proc nvgmtl_zero(p: pointer, slot: cint) {.importc.}
  proc nvgmtl_upload_rect(p: pointer, slot: cint, src: ptr uint8,
      frameW, x, y, rw, rh: cint) {.importc.}
  proc nvgmtl_readback_rect(p: pointer, slot: cint, dst: ptr uint8,
      frameW, x, y, rw, rh: cint) {.importc.}
  proc nvgmtl_copy(p: pointer, dstSlot, srcSlot: cint) {.importc.}
  proc nvgmtl_pattern(p: pointer, px: ptr uint8, w,
      h: cint): cint {.importc.}
  proc nvgmtl_readback(p: pointer, slot: cint,
      dst: ptr uint8) {.importc.}
  proc nvgmtl_device_name(p: pointer, dst: cstring,
      cap: cint): cint {.importc.}

proc mtlAvailable*(): bool =
  ## True when at least one Metal device enumerates (macOS only).
  when defined(macosx):
    nvgmtl_device_count() > 0
  else:
    false

proc buildSlot(ctx: MetalCtx, slot: int, src, name: string) =
  when defined(macosx):
    let rc = nvgmtl_build(ctx.p, cint(slot), src.cstring,
      cint(src.len), name.cstring, cint(name.len))
    if rc != 0:
      raise newException(IOError,
        "Metal pipeline build failed (" & name & "): " & $rc)

proc newMetalCtx*(w, h: int): MetalCtx =
  ## Create a context plus the solid/linear pipelines. Raises on failure.
  when defined(macosx):
    if w <= 0 or h <= 0:
      raise newException(ValueError, "MetalCtx needs positive size")
    let p = nvgmtl_create(cint(w), cint(h))
    if p == nil:
      raise newException(IOError, "no Metal device")
    result = MetalCtx(p: p, w: w, h: h)
    try:
      result.buildSlot(MSlotSolid, solidMsl, "fill_solid")
      result.buildSlot(MSlotLinear, linearMsl, "fill_linear")
      result.buildSlot(MSlotSolidOver, solidOverMsl, "comp_solid_over")
      result.buildSlot(MSlotRadial, radialMsl, "fill_radial")
      result.buildSlot(MSlotBox, boxMsl, "fill_box")
      result.buildSlot(MSlotBlend, blendMsl, "comp_blend")
      result.buildSlot(MSlotShade, shadeMsl, "shade")
      result.buildSlot(MSlotShadeMulti, shadeMultiMsl, "shade_multi")
      result.buildSlot(MSlotPattern, patternMsl, "fill_pattern_nearest")
      result.buildSlot(MSlotBlurH, blurMsl, "blur_h")
      result.buildSlot(MSlotBlurV, blurMsl, "blur_v")
      result.buildSlot(MSlotPatternBilinear, patternBilinearMsl,
        "fill_pattern_bilinear")
      result.buildSlot(MSlotUnsharp, fxMsl, "unsharp")
      result.buildSlot(MSlotMosaic, fxMsl, "mosaic_avg")
      result.buildSlot(MSlotNoiseMono, grainMsl, "noise_mono")
      result.buildSlot(MSlotNoiseColor, grainMsl, "noise_color")
      result.buildSlot(MSlotRipple, warpMsl, "warp_ripple")
      result.buildSlot(MSlotSwirl, warpMsl, "warp_swirl")
      result.buildSlot(MSlotTurb, warpMsl, "field_turb")
      result.buildSlot(MSlotWarp, warpMsl, "warp_domain")
      result.buildSlot(MSlotMotion, warpMsl, "motion_blur")
      result.buildSlot(MSlotMaskAlpha, masksMsl, "mask_from_alpha")
      result.buildSlot(MSlotMaskLuma, masksMsl, "mask_from_luma")
      result.buildSlot(MSlotMaskInvert, masksMsl, "mask_invert")
      result.buildSlot(MSlotMaskCombine, masksMsl, "mask_combine")
      result.buildSlot(MSlotBlitMasked, masksMsl, "blit_masked")
      result.buildSlot(MSlotCompositeOver, masksMsl, "composite_over")
    except IOError:
      nvgmtl_destroy(p)
      result.p = nil
      raise
  else:
    raise newException(IOError, "Metal backend needs macOS")

proc deviceName*(ctx: MetalCtx): string =
  when defined(macosx):
    var buf = newString(256)
    let n = nvgmtl_device_name(ctx.p, buf.cstring, 256)
    if n <= 0:
      return ""
    buf.setLen(n)
    buf
  else:
    ""

proc fillSolid*(ctx: MetalCtx, r, g, b, a: float64) =
  ## Fill the buffer with a straight color. Colors are float64 at the
  ## API boundary like the rest of nvg; the kernel sees float32, so M0
  ## asserts byte-identity only on exactly representable values
  ## (0.0, 0.5, 1.0); general tolerance policy arrives with blending.
  when defined(macosx):
    var col = [cfloat(r), cfloat(g), cfloat(b), cfloat(a)]
    nvgmtl_fill(ctx.p, cint(MSlotSolid), addr col[0], 16)

proc fillLinear*(ctx: MetalCtx, sx, sy, ex, ey: float64, c0,
    c1: Color) =
  ## Linear 2-stop fill mirroring scalar `sample` for basic two-stop
  ## lists at pixel centers, identity map. float32 kernel math means
  ## the test allows 1 LSB (see t_metal).
  when defined(macosx):
    var u = LinearParams(sx: cfloat(sx), sy: cfloat(sy),
      ex: cfloat(ex), ey: cfloat(ey),
      c0: [cfloat(c0.r), cfloat(c0.g), cfloat(c0.b), cfloat(c0.a)],
      c1: [cfloat(c1.r), cfloat(c1.g), cfloat(c1.b), cfloat(c1.a)])
    nvgmtl_fill(ctx.p, cint(MSlotLinear), addr u, cint(sizeof(u)))

proc readback*(ctx: MetalCtx): seq[uint8] =
  when defined(macosx):
    result = newSeq[uint8](ctx.w * ctx.h * 4)
    if result.len > 0:
      nvgmtl_readback(ctx.p, 0, addr result[0])
  else:
    result = @[]

proc upload*(ctx: MetalCtx, pixels: openArray[uint8]) =
  ## Copy straight RGBA8 bytes into the pixel buffer (Surface layout).
  when defined(macosx):
    if pixels.len != ctx.w * ctx.h * 4:
      raise newException(ValueError, "upload size mismatch")
    nvgmtl_upload(ctx.p, 0, unsafeAddr pixels[0])

proc uploadAux*(ctx: MetalCtx, cov: openArray[float32]) =
  ## Copy per-pixel float32 coverage into the aux buffer.
  when defined(macosx):
    if cov.len != ctx.w * ctx.h:
      raise newException(ValueError, "aux upload size mismatch")
    nvgmtl_upload(ctx.p, 1, cast[ptr uint8](unsafeAddr cov[0]))

proc zeroAux*(ctx: MetalCtx) =
  ## Zero the whole aux buffer (Shared storage, no dispatch). Rect
  ## uploads only refresh the bbox, so stale coverage from an earlier
  ## draw must be cleared first.
  when defined(macosx):
    nvgmtl_zero(ctx.p, 1)

proc uploadRect*(ctx: MetalCtx, pixels: openArray[uint8], x, y, rw,
    rh: int) =
  ## Copy a bbox of straight RGBA8 bytes into the pixel buffer
  ## (full-frame Surface layout); rows outside the box are untouched.
  when defined(macosx):
    if pixels.len != ctx.w * ctx.h * 4:
      raise newException(ValueError, "upload size mismatch")
    nvgmtl_upload_rect(ctx.p, 0, unsafeAddr pixels[0], cint(ctx.w),
      cint(x), cint(y), cint(rw), cint(rh))

proc uploadAuxRect*(ctx: MetalCtx, cov: openArray[float32], x, y, rw,
    rh: int) =
  ## Copy a bbox of float32 coverage into the aux buffer; rows
  ## outside the box are untouched (pair with `zeroAux`).
  when defined(macosx):
    if cov.len != ctx.w * ctx.h:
      raise newException(ValueError, "aux upload size mismatch")
    nvgmtl_upload_rect(ctx.p, 1, cast[ptr uint8](unsafeAddr cov[0]),
      cint(ctx.w), cint(x), cint(y), cint(rw), cint(rh))

proc readbackRect*(ctx: MetalCtx, dst: var openArray[uint8], x, y, rw,
    rh: int) =
  ## Copy a bbox out of the pixel buffer into `dst` (full-frame
  ## Surface layout) in place; rows outside the box are untouched.
  when defined(macosx):
    if dst.len != ctx.w * ctx.h * 4:
      raise newException(ValueError, "readback size mismatch")
    nvgmtl_readback_rect(ctx.p, 0, addr dst[0], cint(ctx.w), cint(x),
      cint(y), cint(rw), cint(rh))

proc shadeOver*(ctx: MetalCtx, kind: int, op: CompOp, alpha: float64,
    w: array[16, cfloat], map: Xform, x, y, rw, rh: int) =
  ## Coverage-driven composite for any paint kind under any `CompOp`
  ## (see `shadeMsl`). Payload `w` packs the paint params: solid:
  ## w0 = color; linear: w0.xy = s, w0.zw = e, w1 = c0, w2 = c1;
  ## radial: w0.xy = c, w0.zw = (inr, outr), w1 = c0, w2 = c1; box:
  ## w0.xy = c, w0.zw = (ex, ey), w1.xy = (radius, feather), w2 = c0,
  ## w3 = c1; pattern: w0.xy = o, w0.zw = (ex, ey), w1 = tint,
  ## w2.x = angle, w3 = (imgW, imgH, flags) with flags bit 3
  ## selecting bilinear. `map` is the paint device-to-user map sampled
  ## in user space like scalar `sample` (identity costs nothing:
  ## q = pc exactly in float32). Op ordinal passes through like
  ## `compBlend`. `(x, y, rw, rh)` scopes the dispatch to the draw
  ## bbox (kernels add the origin to their thread id); the coverage
  ## buffer stays full-frame.
  ##
  ## Async: the dispatch is committed without waiting (the previous
  ## one is waited out first); call `sync` before assuming results
  ## are visible. The bridge self-syncs every CPU buffer access, so
  ## only a skipped readback (batching, see `MetalBackend`) can
  ## observe stale data.
  when defined(macosx):
    var u = ShadeJob(kind: cuint(kind), op: cuint(ord(op)),
      alpha: cfloat(alpha), pad: cfloat(0), w: w,
      mapA: [cfloat(map[0]), cfloat(map[2])],
      mapB: [cfloat(map[1]), cfloat(map[3])],
      mapT: [cfloat(map[4]), cfloat(map[5])])
    nvgmtl_fill_async_at(ctx.p, cint(MSlotShade), addr u,
      cint(sizeof(u)), cint(x), cint(y), cint(rw), cint(rh))

proc sync*(ctx: MetalCtx) =
  ## Wait out the outstanding async shade, if any. No-op when idle.
  when defined(macosx):
    nvgmtl_sync(ctx.p)

proc shadeMulti*(ctx: MetalCtx, kind: int, op: CompOp, alpha: float64,
    g0, g1, g2: array[2, float64], stops: openArray[GradientStop],
    map: Xform, x, y, rw, rh: int) =
  ## Multi-stop shade for linear (1), radial (2) and box (3) paints
  ## (see `shadeMultiMsl`) under any `CompOp`, sampling through `map`
  ## like `shadeOver`. `(x, y, rw, rh)` scopes the dispatch to the
  ## draw bbox like `shadeOver`. Geometry like `shadeOver`; `stops` are the
  ## normalized constructor lists, capped at `MaxShadeStops`.
  ## 2 LSB allowance like the source-over tests (float32 stop sampling
  ## + blend). Async like `shadeOver`; pair with `sync` (see
  ## `MetalBackend` batching).
  when defined(macosx):
    var u = MultiParams(kind: cuint(kind), alpha: cfloat(alpha),
      g0: [cfloat(g0[0]), cfloat(g0[1])],
      g1: [cfloat(g1[0]), cfloat(g1[1])],
      g2: [cfloat(g2[0]), cfloat(g2[1])],
      nstops: cuint(stops.len), op: cuint(ord(op)),
      mapA: [cfloat(map[0]), cfloat(map[2])],
      mapB: [cfloat(map[1]), cfloat(map[3])],
      mapT: [cfloat(map[4]), cfloat(map[5])])
    for i in 0 ..< stops.len:
      u.pos[i] = cfloat(stops[i].pos)
      u.col[i] = [cfloat(stops[i].color.r), cfloat(stops[i].color.g),
        cfloat(stops[i].color.b), cfloat(stops[i].color.a)]
    nvgmtl_fill_async_at(ctx.p, cint(MSlotShadeMulti), addr u,
      cint(sizeof(u)), cint(x), cint(y), cint(rw), cint(rh))

proc setPattern*(ctx: MetalCtx, img: Image) =
  ## Upload `img` pixels as the pattern texture.
  when defined(macosx):
    if img == nil or img.w <= 0 or img.h <= 0:
      raise newException(ValueError, "pattern image needs size")
    if img.pixels.len != img.w * img.h * 4:
      raise newException(ValueError, "pattern pixels size mismatch")
    let rc = nvgmtl_pattern(ctx.p, unsafeAddr img.pixels[0],
      cint(img.w), cint(img.h))
    if rc != 0:
      raise newException(IOError, "pattern upload failed: " & $rc)

proc fillPatternNearest*(ctx: MetalCtx, ox, oy, ex, ey,
    angle: float64, tint: Color, img: Image) =
  ## Nearest pattern fill mirroring scalar `sample` at pixel centers,
  ## identity map. Requires `setPattern(img)` first; `img` supplies
  ## size and flags.
  when defined(macosx):
    if ifNearest notin img.flags:
      raise newException(ValueError, "nearest kernel needs ifNearest")
    if abs(ex) < 1e-12 or abs(ey) < 1e-12:
      raise newException(ValueError, "pattern extent needs size")
    var flags = 0u32
    if ifRepeatX in img.flags: flags = flags or 1u32
    if ifRepeatY in img.flags: flags = flags or 2u32
    if ifFlipY in img.flags: flags = flags or 4u32
    var u = PatternParams(ox: cfloat(ox), oy: cfloat(oy),
      ex: cfloat(ex), ey: cfloat(ey),
      tint: [cfloat(tint.r), cfloat(tint.g), cfloat(tint.b),
        cfloat(tint.a)],
      angle: cfloat(angle), pad: cfloat(0),
      imgW: cuint(img.w), imgH: cuint(img.h), flags: cuint(flags))
    nvgmtl_fill(ctx.p, cint(MSlotPattern), addr u, cint(sizeof(u)))

proc fillPatternBilinear*(ctx: MetalCtx, ox, oy, ex, ey,
    angle: float64, tint: Color, img: Image) =
  ## Bilinear pattern fill mirroring scalar `sampleImage` at pixel
  ## centers, identity map. Requires `setPattern(img)` first; `img`
  ## supplies size and flags and must not set ifNearest.
  when defined(macosx):
    if ifNearest in img.flags:
      raise newException(ValueError, "bilinear kernel needs filtering")
    if abs(ex) < 1e-12 or abs(ey) < 1e-12:
      raise newException(ValueError, "pattern extent needs size")
    var flags = 0u32
    if ifRepeatX in img.flags: flags = flags or 1u32
    if ifRepeatY in img.flags: flags = flags or 2u32
    if ifFlipY in img.flags: flags = flags or 4u32
    var u = PatternParams(ox: cfloat(ox), oy: cfloat(oy),
      ex: cfloat(ex), ey: cfloat(ey),
      tint: [cfloat(tint.r), cfloat(tint.g), cfloat(tint.b),
        cfloat(tint.a)],
      angle: cfloat(angle), pad: cfloat(0),
      imgW: cuint(img.w), imgH: cuint(img.h), flags: cuint(flags))
    nvgmtl_fill(ctx.p, cint(MSlotPatternBilinear), addr u,
      cint(sizeof(u)))

proc boxBlur*(ctx: MetalCtx, radius: int) =
  ## Separable box blur mirroring scalar `boxBlur`: horizontal pass
  ## into aux, vertical pass back into pixels. Integer math, so
  ## byte-identical to the CPU. Non-positive radii are a no-op.
  when defined(macosx):
    if radius <= 0: return
    var u = BlurParams(radius: cint(radius))
    nvgmtl_fill(ctx.p, cint(MSlotBlurH), addr u, cint(sizeof(u)))
    nvgmtl_fill(ctx.p, cint(MSlotBlurV), addr u, cint(sizeof(u)))

proc gaussianBlur*(ctx: MetalCtx, sigma: float64, boxes = 3) =
  ## Gaussian-like blur mirroring scalar `gaussianBlur`: the same
  ## `boxWidthsForSigma` widths as repeated box passes.
  when defined(macosx):
    for w in boxWidthsForSigma(sigma, boxes):
      ctx.boxBlur((w - 1) div 2)

proc unsharpMask*(ctx: MetalCtx, radius: int, amount: float64) =
  ## Unsharp mask mirroring scalar `unsharpMask`: stashes the original
  ## in spare slot 2, runs the box blur, then combines. Float32 math,
  ## so the pair agrees within 2 LSB. Non-positive radius or amount
  ## is a no-op.
  when defined(macosx):
    if radius <= 0 or amount <= 0.0: return
    nvgmtl_copy(ctx.p, 2, 0)
    ctx.boxBlur(radius)
    var u = SharpParams(amount: cfloat(amount))
    nvgmtl_fill(ctx.p, cint(MSlotUnsharp), addr u, cint(sizeof(u)))

proc mosaic*(ctx: MetalCtx, cell: int) =
  ## Mosaic mirroring scalar `mosaic`: averages into aux, then copies
  ## back to pixels. Integer math, so byte-identical to the CPU.
  ## Cells of size 1 or less are a no-op.
  when defined(macosx):
    if cell <= 1: return
    var u = MosParams(cell: cint(cell))
    nvgmtl_fill(ctx.p, cint(MSlotMosaic), addr u, cint(sizeof(u)))
    nvgmtl_copy(ctx.p, 0, 1)

proc monoNoise*(ctx: MetalCtx, amount: float64, seed: uint32 = 0,
    kind: NoiseKind = nkUniform) =
  ## Monochrome grain mirroring scalar `monoNoise`: per-pixel integer
  ## delta from the lattice hash, same channel shift. Integer math,
  ## so byte-identical to the CPU. Non-positive `amount` is a no-op.
  when defined(macosx):
    let a = noiseAmp(amount)
    if a <= 0: return
    let mode = if kind == nkUniform: 0 else: 1
    var u = NoiseParams(amp: cint(a), seed: cuint(seed),
      mode: cint(mode))
    nvgmtl_fill(ctx.p, cint(MSlotNoiseMono), addr u, cint(sizeof(u)))

proc colorNoise*(ctx: MetalCtx, amount: float64, seed: uint32 = 0,
    kind: NoiseKind = nkUniform) =
  ## Chromatic grain mirroring scalar `colorNoise`: independent hash
  ## streams per channel. Integer math, so byte-identical to the CPU.
  ## Non-positive `amount` is a no-op.
  when defined(macosx):
    let a = noiseAmp(amount)
    if a <= 0: return
    let mode = if kind == nkUniform: 0 else: 1
    var u = NoiseParams(amp: cint(a), seed: cuint(seed),
      mode: cint(mode))
    nvgmtl_fill(ctx.p, cint(MSlotNoiseColor), addr u, cint(sizeof(u)))

proc ripple*(ctx: MetalCtx, amp, period: float64, phase = 0.0) =
  ## Sine displacement mirroring scalar `ripple`: the kernel reads
  ## pixels and writes aux, then the caller copies aux back. float32
  ## trig and sampling, so the pair agrees within 1 LSB.
  ## Non-positive `amp` or `period` is a no-op.
  when defined(macosx):
    if amp <= 0.0 or period <= 0.0: return
    var u = RippleParams(amp: cfloat(amp), period: cfloat(period),
      phase: cfloat(phase), pad: 0)
    nvgmtl_fill(ctx.p, cint(MSlotRipple), addr u, cint(sizeof(u)))
    nvgmtl_copy(ctx.p, 0, 1)

proc swirl*(ctx: MetalCtx, cx, cy, radius, angle: float64) =
  ## Rotation warp mirroring scalar `swirl`: reads pixels, writes
  ## aux, copies back. float32 math, so the pair agrees within
  ## 1 LSB. Zero `angle` or non-positive `radius` is a no-op.
  when defined(macosx):
    if angle == 0.0 or radius <= 0.0: return
    var u = SwirlParams(cx: cfloat(cx), cy: cfloat(cy),
      radius: cfloat(radius), angle: cfloat(angle))
    nvgmtl_fill(ctx.p, cint(MSlotSwirl), addr u, cint(sizeof(u)))
    nvgmtl_copy(ctx.p, 0, 1)

proc turbulence*(ctx: MetalCtx, scale: float64, octaves = 4,
    seed: uint32 = 0) =
  ## fBm field mirroring scalar `turbulence`: in-place RGB write,
  ## alpha preserved. float32 fBm summation, so the pair agrees
  ## within 2 LSB. Non-positive `scale` is a no-op.
  when defined(macosx):
    if scale <= 0.0: return
    var u = TurbParams(freq: cfloat(1.0 / scale),
      oct: cint(clamp(octaves, 1, 8)), seed: cuint(seed), pad: 0)
    nvgmtl_fill(ctx.p, cint(MSlotTurb), addr u, cint(sizeof(u)))

proc domainWarp*(ctx: MetalCtx, scale, warpAmp: float64,
    octaves = 4, seed: uint32 = 0) =
  ## Turbulent displacement mirroring scalar `domainWarp`: reads
  ## pixels, writes aux, copies back. float32 math, so the pair
  ## agrees within 2 LSB. Non-positive `scale`/`warpAmp` is a no-op.
  when defined(macosx):
    if scale <= 0.0 or warpAmp <= 0.0: return
    var u = WarpParams(freq: cfloat(1.0 / scale),
      amp: cfloat(warpAmp), oct: cint(clamp(octaves, 1, 8)),
      seed: cuint(seed))
    nvgmtl_fill(ctx.p, cint(MSlotWarp), addr u, cint(sizeof(u)))
    nvgmtl_copy(ctx.p, 0, 1)

proc motionBlur*(ctx: MetalCtx, directionDeg, length: float64,
    taps = 9) =
  ## Directional blur mirroring scalar `motionBlur`: reads pixels,
  ## writes aux, copies back. Degrees in, full 360 circle. float32
  ## math, so the pair agrees within 1 LSB. Non-positive `length`
  ## or `taps < 2` is a no-op.
  when defined(macosx):
    if length <= 0.0 or taps < 2: return
    var u = MotionParams(degrees: cfloat(directionDeg),
      length: cfloat(length), taps: cint(taps), pad: 0)
    nvgmtl_fill(ctx.p, cint(MSlotMotion), addr u, cint(sizeof(u)))
    nvgmtl_copy(ctx.p, 0, 1)

proc uploadAuxBytes*(ctx: MetalCtx, pixels: openArray[uint8]) =
  ## Copy straight RGBA8 bytes into the aux buffer (same byte size as
  ## the pixel buffer; the blur passes already ping-pong RGBA8 through
  ## it). Second-mask staging for `maskCombine`.
  when defined(macosx):
    if pixels.len != ctx.w * ctx.h * 4:
      raise newException(ValueError, "aux upload size mismatch")
    nvgmtl_upload(ctx.p, 1, unsafeAddr pixels[0])

proc maskFromAlpha*(ctx: MetalCtx) =
  ## In-place white mask from the buffer alpha, mirroring scalar
  ## `maskFromAlpha`. Integer copy, so byte-identical to the CPU.
  when defined(macosx):
    nvgmtl_fill(ctx.p, cint(MSlotMaskAlpha), nil, 0)

proc maskFromLuminance*(ctx: MetalCtx) =
  ## In-place Rec.601 luminance mask, mirroring scalar
  ## `maskFromLuminance`. float32 math, so the pair agrees within
  ## 1 LSB.
  when defined(macosx):
    nvgmtl_fill(ctx.p, cint(MSlotMaskLuma), nil, 0)

proc maskInvert*(ctx: MetalCtx) =
  ## In-place alpha complement, mirroring scalar `maskInvert`.
  ## Integer math, so byte-identical to the CPU.
  when defined(macosx):
    nvgmtl_fill(ctx.p, cint(MSlotMaskInvert), nil, 0)

proc maskCombine*(ctx: MetalCtx, op: int) =
  ## In-place alpha combine with the aux-staged second mask (upload it
  ## via `uploadAuxBytes` first), mirroring scalar `maskCombine`.
  ## `op` ordinals mirror `MaskOp` (`mAdd` = 0 .. `mDifference` = 3).
  ## float32 math, so the pair agrees within 1 LSB.
  when defined(macosx):
    if op < 0 or op > 3:
      raise newException(ValueError, "mask op needs 0..3")
    var u = MaskCombParams(op: cuint(op))
    nvgmtl_fill(ctx.p, cint(MSlotMaskCombine), addr u, cint(sizeof(u)))

proc uploadSpareBytes*(ctx: MetalCtx, pixels: openArray[uint8]) =
  ## Copy straight RGBA8 bytes into the spare buffer (buffer 4 in
  ## kernels). Mask staging for `blitMasked`.
  when defined(macosx):
    if pixels.len != ctx.w * ctx.h * 4:
      raise newException(ValueError, "spare upload size mismatch")
    nvgmtl_upload(ctx.p, 2, unsafeAddr pixels[0])

proc blitMasked*(ctx: MetalCtx, dx, dy: int, op: CompOp) =
  ## Masked composite mirroring scalar `blitMasked`: dst in the pixel
  ## buffer in place, src staged in aux (`uploadAuxBytes`), mask in
  ## spare (`uploadSpareBytes`). Same-size inputs required (scalar
  ## fallback otherwise); `dx`/`dy` shift the source sampling with
  ## OOB reads transparent and OOB dst writes skipped. Zero effective
  ## alpha skips like the scalar guards. Tiers match `compBlend`:
  ## 1 LSB separable/Porter-Duff, 2 LSB non-separable.
  when defined(macosx):
    var u = BlitParams(dx: cint(dx), dy: cint(dy), op: cuint(ord(op)),
      pad: 0)
    nvgmtl_fill(ctx.p, cint(MSlotBlitMasked), addr u, cint(sizeof(u)))

proc compositeOver*(ctx: MetalCtx, dx, dy: int, op: CompOp) =
  ## Offset composite mirroring scalar `compositeOver`: dst in the
  ## pixel buffer in place, layer staged in aux (`uploadAuxBytes`).
  ## Same-size inputs required; OOB and zero-alpha rules like
  ## `blitMasked`. Same 1/2 LSB tiers.
  when defined(macosx):
    var u = BlitParams(dx: cint(dx), dy: cint(dy), op: cuint(ord(op)),
      pad: 0)
    nvgmtl_fill(ctx.p, cint(MSlotCompositeOver), addr u,
      cint(sizeof(u)))

proc compBlend*(ctx: MetalCtx, op: CompOp, r, g, b, a,
    cov: float64) =
  ## Composite a straight color onto the buffer under any `CompOp`,
  ## mirroring scalar `blendPixel`. `cov` scales the source alpha like
  ## the rasterizer coverage mask. Ordinal is passed through, so new
  ## appended ops work without bridge changes.
  when defined(macosx):
    var u = BlendParams(
      col: [cfloat(r), cfloat(g), cfloat(b), cfloat(a)],
      op: cuint(ord(op)), cov: cfloat(cov))
    nvgmtl_fill(ctx.p, cint(MSlotBlend), addr u, cint(sizeof(u)))

proc compSolidOver*(ctx: MetalCtx, r, g, b, a: float64) =
  ## Source-over composite of a straight color onto the buffer content,
  ## mirroring scalar `blendPixel` (coverage 1). Each thread owns its
  ## pixel, so the in-place read-modify-write needs no ordering.
  when defined(macosx):
    var col = [cfloat(r), cfloat(g), cfloat(b), cfloat(a)]
    nvgmtl_fill(ctx.p, cint(MSlotSolidOver), addr col[0], 16)

proc fillRadial*(ctx: MetalCtx, cx, cy, inr, outr: float64, c0,
    c1: Color) =
  ## Radial 2-stop fill mirroring scalar `sample` at pixel centers,
  ## identity map. 1 LSB allowance like `fillLinear`.
  when defined(macosx):
    var u = RadialParams(cx: cfloat(cx), cy: cfloat(cy),
      inr: cfloat(inr), outr: cfloat(outr),
      c0: [cfloat(c0.r), cfloat(c0.g), cfloat(c0.b), cfloat(c0.a)],
      c1: [cfloat(c1.r), cfloat(c1.g), cfloat(c1.b), cfloat(c1.a)])
    nvgmtl_fill(ctx.p, cint(MSlotRadial), addr u, cint(sizeof(u)))

proc fillBox*(ctx: MetalCtx, cx, cy, ex, ey, radius,
    feather: float64, c0, c1: Color) =
  ## Box 2-stop fill mirroring scalar `sample` at pixel centers,
  ## identity map. 1 LSB allowance like `fillLinear`.
  when defined(macosx):
    var u = BoxParams(cx: cfloat(cx), cy: cfloat(cy),
      ex: cfloat(ex), ey: cfloat(ey), radius: cfloat(radius),
      feather: cfloat(feather), pad: [cfloat(0), cfloat(0)],
      c0: [cfloat(c0.r), cfloat(c0.g), cfloat(c0.b), cfloat(c0.a)],
      c1: [cfloat(c1.r), cfloat(c1.g), cfloat(c1.b), cfloat(c1.a)])
    nvgmtl_fill(ctx.p, cint(MSlotBox), addr u, cint(sizeof(u)))

proc close*(ctx: MetalCtx) =
  ## Release the device resources. Deterministic; double-close safe
  ## (second call is a no-op). The `=destroy` hook runs the same path,
  ## so a dropped context is still released by the GC.
  when defined(macosx):
    if ctx.p != nil:
      nvgmtl_destroy(ctx.p)
      ctx.p = nil
