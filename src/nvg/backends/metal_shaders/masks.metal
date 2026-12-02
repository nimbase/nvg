#include <metal_stdlib>
using namespace metal;
// Pure mask builders mirroring scalar `layer.nim`: white RGB with the
// derived alpha. Unary kernels run in place on buffer(0); `mask_combine`
// reads the second mask from buffer(3) (aux as byte scratch, same shape
// as the blur passes) and writes back in place. Each thread owns its
// pixel, so the in-place read-modify-write needs no ordering.
kernel void mask_from_alpha(device uchar4 *io [[buffer(0)]],
                            constant uint2 &dims [[buffer(2)]],
                            uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  uint i = gid.y * dims.x + gid.x;
  uchar a = io[i].a;
  io[i] = uchar4(255u, 255u, 255u, a);
}
kernel void mask_invert(device uchar4 *io [[buffer(0)]],
                        constant uint2 &dims [[buffer(2)]],
                        uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  uint i = gid.y * dims.x + gid.x;
  uint a = uint(io[i].a);
  io[i] = uchar4(255u, 255u, 255u, uchar(255u - a));
}
// Rec.601 luma of straight channels scaled by alpha, mirroring scalar
// `maskFromLuminance`. CPU sums in float64, this in float32, so the
// pair agrees within 1 LSB.
kernel void mask_from_luma(device uchar4 *io [[buffer(0)]],
                           constant uint2 &dims [[buffer(2)]],
                           uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  uint i = gid.y * dims.x + gid.x;
  uchar4 p = io[i];
  float r = float(p.r) * (1.0 / 255.0);
  float g = float(p.g) * (1.0 / 255.0);
  float b = float(p.b) * (1.0 / 255.0);
  float a = float(p.a) * (1.0 / 255.0);
  float lum = (0.299 * r + 0.587 * g + 0.114 * b) * a;
  io[i] = uchar4(255u, 255u, 255u,
                 uchar(saturate(lum) * 255.0 + 0.5));
}
// Alpha combine mirroring scalar `maskCombine`: op 0 add (max),
// 1 subtract (a*(1-b)), 2 intersect (min), 3 difference (abs).
// Float32 normalize/combine/denormalize vs float64 on the CPU, so
// the pair agrees within 1 LSB.
struct MaskCombP { uint op; };
kernel void mask_combine(device uchar4 *io [[buffer(0)]],
                         constant MaskCombP &u [[buffer(1)]],
                         constant uint2 &dims [[buffer(2)]],
                         device uchar4 *b [[buffer(3)]],
                         uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  uint i = gid.y * dims.x + gid.x;
  float aa = float(io[i].a) * (1.0 / 255.0);
  float ba = float(b[i].a) * (1.0 / 255.0);
  float m;
  switch (u.op) {
    case 0: m = max(aa, ba); break;
    case 1: m = aa * (1.0 - ba); break;
    case 2: m = min(aa, ba); break;
    default: m = abs(aa - ba); break;
  }
  io[i] = uchar4(255u, 255u, 255u,
                 uchar(saturate(m) * 255.0 + 0.5));
}
// Masked/offset compositing mirroring scalar `blitMasked` and
// `compositeOver` (same-size inputs; scalar fallback otherwise).
// dst lives in buffer(0) in place, src/layer in buffer(3) (aux),
// mask in buffer(4) (spare). Each dst thread maps to source pixel
// (x-dx, y-dy); out-of-range source reads are transparent (matching
// the scalar OOB-mask-0 / blendPixel-OOB-skip rules), and zero
// effective alpha skips the blend like the scalar `continue` guards.
// Blend helpers mirror `blendMsl`/`shadeMsl` (kept in sync by the
// M4/M11-style tests).
float mblend2(uint op, float cs, float cb) {
  switch (op) {
    case 11: return cs * cb;
    case 12: return cs + cb - cs * cb;
    case 13:
      return cb <= 0.5 ? 2.0 * cs * cb
                       : 1.0 - 2.0 * (1.0 - cs) * (1.0 - cb);
    case 14: return min(cs, cb);
    case 15: return max(cs, cb);
    case 16:
      if (cs <= 0.0) return 0.0;
      if (cb >= 1.0) return 1.0;
      return min(1.0, cs / (1.0 - cb));
    case 17:
      if (cs >= 1.0) return 1.0;
      if (cb <= 0.0) return 0.0;
      return 1.0 - min(1.0, (1.0 - cs) / cb);
    case 18:
      return cs <= 0.5 ? 2.0 * cs * cb
                       : 1.0 - 2.0 * (1.0 - cs) * (1.0 - cb);
    case 19: {
      if (cs <= 0.5) return cb - (1.0 - 2.0 * cs) * cb * (1.0 - cb);
      float d = cb <= 0.25 ? ((16.0 * cb - 12.0) * cb + 4.0) * cb
                           : sqrt(cb);
      return cb + (2.0 * cs - 1.0) * (d - cb);
    }
    case 20: return abs(cs - cb);
    default: return cs + cb - 2.0 * cs * cb;
  }
}
float mlum2(float3 c) { return 0.3 * c.r + 0.59 * c.g + 0.11 * c.b; }
float3 mclip2(float3 c) {
  float l = mlum2(c);
  float n = min(c.r, min(c.g, c.b));
  float x = max(c.r, max(c.g, c.b));
  float3 r = c;
  if (n < 0.0) r = l + ((c - l) * l / (l - n));
  if (x > 1.0) r = l + ((r - l) * (1.0 - l) / (x - l));
  return r;
}
float3 msetlum2(float3 c, float l) {
  float d = l - mlum2(c);
  return mclip2(c + d);
}
float msat2(float3 c) {
  return max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b));
}
float3 msetsat2(float3 c, float s) {
  float vals[3] = {c.r, c.g, c.b};
  float mx = max(c.r, max(c.g, c.b));
  float mn = min(c.r, min(c.g, c.b));
  if (mx == mn) return float3(0.0);
  int iMax = c.r == mx ? 0 : (c.g == mx ? 1 : 2);
  int iMin = c.r == mn ? 0 : (c.g == mn ? 1 : 2);
  int iMid = 3 - iMax - iMin;
  float o[3] = {0.0, 0.0, 0.0};
  o[iMax] = s;
  o[iMid] = ((vals[iMid] - vals[iMin]) * s) / (vals[iMax] - vals[iMin]);
  return float3(o[0], o[1], o[2]);
}
void blendInto(device uchar4 *io, uint i, float3 sr3, float sa, uint op) {
  float4 dd = float4(io[i]) * (1.0 / 255.0);
  if (op == 0u) {
    if (sa <= 0.0) return;
    float inv = 1.0 - sa;
    float3 rgb = sr3 * sa + dd.rgb * inv;
    float a = sa + dd.a * inv;
    io[i] = uchar4(saturate(float4(rgb, a)) * 255.0 + 0.5);
    return;
  }
  float3 csr = sr3 * sa;
  float3 cdr = dd.rgb * dd.a;
  float da = dd.a;
  float3 cor;
  float ao;
  switch (op) {
    case 1: cor = csr * da; ao = sa * da; break;
    case 2: cor = csr * (1.0 - da); ao = sa * (1.0 - da); break;
    case 3: cor = csr * da + cdr * (1.0 - sa); ao = da; break;
    case 4: cor = csr * (1.0 - da) + cdr; ao = sa + da * (1.0 - sa); break;
    case 5: cor = cdr * sa; ao = da * sa; break;
    case 6: cor = cdr * (1.0 - sa); ao = da * (1.0 - sa); break;
    case 7: cor = csr * (1.0 - da) + cdr * sa; ao = sa; break;
    case 8:
      cor = csr + cdr;
      ao = min(1.0, sa + da);
      break;
    case 9: cor = csr; ao = sa; break;
    case 10:
      cor = csr * (1.0 - da) + cdr * (1.0 - sa);
      ao = sa + da - 2.0 * sa * da;
      break;
    default: {
      float3 br = float3(mblend2(op, sr3.r, dd.r),
                         mblend2(op, sr3.g, dd.g),
                         mblend2(op, sr3.b, dd.b));
      if (op >= 22u) {
        float3 sc = sr3;
        float3 dc = dd.rgb;
        if (op == 22u) {
          br = msetlum2(msetsat2(sc, msat2(dc)), mlum2(dc));
        } else if (op == 23u) {
          br = msetlum2(msetsat2(dc, msat2(sc)), mlum2(dc));
        } else if (op == 24u) {
          br = msetlum2(sc, mlum2(dc));
        } else {
          br = msetlum2(dc, mlum2(sc));
        }
      }
      cor = (1.0 - da) * sa * sr3 + (1.0 - sa) * da * dd.rgb + sa * da * br;
      ao = sa + da * (1.0 - sa);
      break;
    }
  }
  if (ao <= 1e-6) {
    io[i] = uchar4(0, 0, 0, 0);
  } else {
    io[i] = uchar4(saturate(float4(cor / ao, ao)) * 255.0 + 0.5);
  }
}
struct BlitP { int dx; int dy; uint op; uint _p; };
kernel void blit_masked(device uchar4 *dst [[buffer(0)]],
                        constant BlitP &u [[buffer(1)]],
                        constant uint2 &dims [[buffer(2)]],
                        device uchar4 *src [[buffer(3)]],
                        device uchar4 *mask [[buffer(4)]],
                        uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  int sx = int(gid.x) - u.dx;
  int sy = int(gid.y) - u.dy;
  if (sx < 0 || sy < 0 || sx >= int(dims.x) || sy >= int(dims.y)) return;
  uint si = uint(sy) * dims.x + uint(sx);
  float ma = float(mask[si].a) * (1.0 / 255.0);
  if (ma <= 0.0) return;
  uchar4 sp = src[si];
  float sa = float(sp.a) * (1.0 / 255.0) * ma;
  if (sa <= 0.0) return;
  float3 sr3 = float3(float(sp.r), float(sp.g), float(sp.b)) *
      (1.0 / 255.0);
  blendInto(dst, gid.y * dims.x + gid.x, sr3, sa, u.op);
}
kernel void composite_over(device uchar4 *dst [[buffer(0)]],
                           constant BlitP &u [[buffer(1)]],
                           constant uint2 &dims [[buffer(2)]],
                           device uchar4 *lyr [[buffer(3)]],
                           uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  int sx = int(gid.x) - u.dx;
  int sy = int(gid.y) - u.dy;
  if (sx < 0 || sy < 0 || sx >= int(dims.x) || sy >= int(dims.y)) return;
  uint si = uint(sy) * dims.x + uint(sx);
  uchar4 lp = lyr[si];
  float la = float(lp.a) * (1.0 / 255.0);
  if (la <= 0.0) return;
  float3 lr3 = float3(float(lp.r), float(lp.g), float(lp.b)) *
      (1.0 / 255.0);
  blendInto(dst, gid.y * dims.x + gid.x, lr3, la, u.op);
}
