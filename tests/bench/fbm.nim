## Scalar filter timing probe (roadmap item 5).
##
## One `cpuTime()` loop over the lemons photo per filter, same pattern
## as `examples/jit.nim:35`. Prints ms per filter to stdout; writes no
## files. Purpose: confirm everything except `turbulence`/`domainWarp`
## is noise-floor. Params mirror the `examples/effects.nim` defaults.
## Run from the package root:
##   clue build tests/bench/fbm.nim --out:/tmp/fbm && /tmp/fbm

import std/os
import std/times
import nvg

const Photo = "tests/data/pexels-tubusan-5773749.jpg"

proc loadPhoto(): Surface =
  let data = readFile(Photo)
  let d = decodeRgba8(data.toOpenArrayByte(0, data.len - 1))
  if not d.ok:
    quit "cannot decode photo: " & Photo
  result = newSurface(d.w, d.h)
  result.pixels = d.pixels

template timed(name: string, body: untyped) =
  block:
    let s {.inject.} = loadPhoto()
    let t0 = cpuTime()
    body
    let ms = (cpuTime() - t0) * 1000.0
    echo name, ": ", ms, " ms"

proc main() =
  let probe = loadPhoto()
  echo "photo: ", probe.w, "x", probe.h
  timed("mosaic(12)"): s.mosaic(12)
  timed("boxBlur(8)"): s.boxBlur(8)
  timed("gaussianBlur(2.0)"): s.gaussianBlur(2.0)
  timed("unsharpMask(3, 1.0)"): s.unsharpMask(3, 1.0)
  timed("monoNoise(0.15)"): s.monoNoise(0.15, 1)
  timed("colorNoise(0.15)"): s.colorNoise(0.15, 1)
  timed("monoNoise-gauss(0.15)"): s.monoNoise(0.15, 1, nkGaussian)
  timed("colorNoise-gauss(0.15)"): s.colorNoise(0.15, 1, nkGaussian)
  timed("ripple(3, 64)"): s.ripple(3.0, 64.0)
  timed("motionBlur(25, 12)"): s.motionBlur(25.0, 12.0, 9)
  timed("turbulence(64, 4)"): s.turbulence(64.0, 4, 0)
  timed("domainWarp(32, 6)"): s.domainWarp(32.0, 6.0, 4, 0)

when isMainModule:
  main()
