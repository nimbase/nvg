nvg examples

Each file is a standalone program that renders a PNG into `examples/out/`
(override with an argument: `nim c -r examples/basic.nim /tmp/shots`).

Run them all (sh):
```
for f in examples/*.nim; do nim c -r "$f"; done
```
The JIT examples define nvgJit via examples/config.nims (others must NOT
pass it):
```
nim c -r -d:nvgJit examples/jit.nim
```
The text example needs a font file (or TEXT_FONT set), and forces JIT:
```
nim c -r examples/text.nim -- /path/to/font.ttf
```
The mark/curve/warp examples need a font file too (plain CPU backend):
```
nim c -r examples/text_mark.nim -- /path/to/font.ttf
nim c -r examples/text_curve.nim -- /path/to/font.ttf
nim c -r examples/text_warp.nim -- /path/to/font.ttf
```

The gpu example needs a font file too, and forces the Metal backend
```
nim c -r examples/gpu.nim -- /path/to/font.ttf
```

| file            | shows                                              |
|-----------------|----------------------------------------------------|
| `basic.nim`     | shapes, solid fills/strokes, translucent overlap   |
| `gradients.nim` | linear, radial, box, multi-stop (+ hard stop)      |
| `strokes.nim`   | caps, joins, dashes                                |
| `patterns.nim`  | image patterns: clamp/repeat/flip/tint, bilinear   |
| `blends.nim`    | composite ops over a shared backdrop               |
| `masks.nim`     | offscreen layers + alpha masks                     |
| `paths.nim`     | stars, polygons, fill rules, path measurement      |
| `jit.nim`       | CPU vs JIT backend, pixel-identity check           |
| `text.nim`      | sizes, 3x4 alignment grid, spacing, line height, paints |
| `images.nim`    | image file loading into pattern paints           |
| `svg.nim`       | SVG subset: direct render + registry patterns      |
| `gpu.nim`       | all features through the Metal backend + blur      |
| `kaleidoscope.nim` | mirrored photo wedges (CPU, or Metal with nvgMetal) |
| `effects.nim`   | photo effects CLI: mosaic/blur/gauss/sharpen, grain |
|                 | (mono/color, uniform/soft), ripple, swirl, motion  |
|                 | blur, turbulence, domain warp; --backend cpu|metal  |
| `filters.nim`   | same filters on a synthetic scene (no photo needed) |
| `midsummer.nim` | A4 book pages of Midsummer II.1 with line guides    |
| `textbox.nim`   | text boxes: align, justify, valign, overflow, fit    |
| `text_mark.nim` | span background fills: marks, gradient mark, wrap  |
| `text_curve.nim` | text on a path: offsets, circle/wave guides, fit   |
| `text_warp.nim` | envelope warps: 12-kind gallery, sweeps, knobs     |
