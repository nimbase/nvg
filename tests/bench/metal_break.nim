## Probe: per-draw cost breakdown for a small rect on a large canvas.
## Run: clue build tests/bench/metal_break.nim --out:/tmp/metal_break && /tmp/metal_break
## Uses MetalCtx directly with synthetic coverage to isolate:
## zeroAux, uploadRect, uploadAuxRect, shade dispatch (bbox vs zero vs
## full coverage), readbackRect.
import std/monotimes
import std/times
import nvg
import nvg/backends/metal

const W = 800
const H = 600
const N = 50

when defined(macosx) and defined(nvgMetal):
  if not mtlAvailable():
    echo "no Metal device"
  else:
    var ctx = newMetalCtx(W, H)
    var px = newSeq[uint8](W * H * 4)
    for i in 0 ..< px.len:
      px[i] = uint8(i mod 251)
    var cov = newSeq[float32](W * H)
    # 64x64 coverage block at (100, 100).
    for y in 100 ..< 164:
      for x in 100 ..< 164:
        cov[y * W + x] = 1.0
    var w: array[16, cfloat]
    w[0] = 0.8; w[1] = 0.1; w[2] = 0.2; w[3] = 1.0
    let map = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0]
    ctx.upload(px)
    ctx.uploadAux(cov)
    # Warm up.
    ctx.shadeOver(0, coSourceOver, 1.0, w, map, 0, 0, W, H)
    template bench(name: string, body: untyped) =
      let t0 = getMonoTime()
      for i in 0 ..< N:
        body
      let ns = (getMonoTime() - t0).inNanoseconds div N
      echo name & ": " & $ns & " ns/draw (N=" & $N & ")"
    bench("zeroAux"):
      ctx.zeroAux()
    bench("uploadRect 64x64"):
      ctx.uploadRect(px, 100, 100, 64, 64)
    bench("uploadAuxRect 64x64"):
      ctx.uploadAuxRect(cov, 100, 100, 64, 64)
    bench("shade bbox-coverage"):
      ctx.shadeOver(0, coSourceOver, 1.0, w, map, 100, 100, 64, 64)
    ctx.zeroAux()
    bench("shade zero-coverage (launch floor)"):
      ctx.shadeOver(0, coSourceOver, 1.0, w, map, 0, 0, W, H)
    for i in 0 ..< cov.len:
      cov[i] = 1.0
    ctx.uploadAux(cov)
    bench("shade full-coverage (exec ceiling)"):
      ctx.shadeOver(0, coSourceOver, 1.0, w, map, 0, 0, W, H)
    bench("readbackRect 64x64"):
      ctx.readbackRect(px, 100, 100, 64, 64)
    ctx.close()
    # Canvas-level CPU baseline (no GPU): path + coverage + raster.
    var cc = newCanvas(W, H)
    cc.setFillColor(rgbf(0.8, 0.1, 0.2))
    cc.beginPath()
    cc.rect(100.0, 100.0, 64.0, 64.0)
    cc.fill()
    let t1 = getMonoTime()
    for i in 0 ..< N:
      cc.beginPath()
      cc.rect(100.0, 100.0, 64.0, 64.0)
      cc.fill()
    echo "cpu canvas 64x64: " & $((getMonoTime() - t1).inNanoseconds div N) &
      " ns/draw (N=" & $N & ")"
else:
  echo "needs macosx + nvgMetal"
