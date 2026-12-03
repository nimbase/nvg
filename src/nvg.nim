## Pure-Nim antialiased 2D vector drawing (NanoVG-inspired).
##
## Redesigned immediate-mode API on `Canvas` (see `nvg/canvas`).
## V1 renders to a CPU `Surface`; `nvg/backends/backend` keeps the seam
## for a future GPU renderer. Text shapes via harfnim into path fills/strokes
## (see `nvg/text`).

import ./nvg/types
import ./nvg/transform
import ./nvg/path
import ./nvg/hintfit
import ./nvg/images
import ./nvg/paint
import ./nvg/surface
import ./nvg/raster
import ./nvg/dash
import ./nvg/pathmeasure
import ./nvg/layer
import ./nvg/text
import ./nvg/backends/jitctx
when defined(nvgJit):
  import ./nvg/backends/jit
import ./nvg/backends/backend
import ./nvg/canvas
import ./nvg/svg
import ./nvg/lottie
import ./nvg/textpath
import ./nvg/textwarp
import ./nvg/textcurve

export types
export transform
export path
export hintfit
export images
export paint
export surface
export raster
export dash
export pathmeasure
export layer
export text
export svg
export lottie
export textpath
export textcurve
export textwarp
export jitctx
when defined(nvgJit):
  export jit
export backend
export canvas
