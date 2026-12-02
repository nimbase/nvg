## Probe: per-draw Metal transfer cost for a small rect on a large canvas.
## Run: clue build tests/bench/metal_rect.nim --out:/tmp/metal_rect && /tmp/metal_rect
## (tests/config.nims defines nvgMetal on macOS.)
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
    let mb = newMetalBackend(W, H)
    var c = newCanvas(W, H, mb)
    c.setFillColor(rgbf(0.8, 0.1, 0.2))
    c.beginPath()
    c.rect(10.0, 10.0, 64.0, 64.0)
    c.fill() # warm up pipelines
    let t0 = getMonoTime()
    for i in 0 ..< N:
      c.beginPath()
      c.rect(100.0, 100.0, 64.0, 64.0)
      c.fill()
    let ns = (getMonoTime() - t0).inNanoseconds div N
    echo "metal 64x64 rect on 800x600: ", ns, " ns/draw (N=", N, ")"
    mb.close()
else:
  echo "needs macosx + nvgMetal"
