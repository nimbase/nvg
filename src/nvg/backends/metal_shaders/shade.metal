#include <metal_stdlib>
using namespace metal;
// Generalized coverage-driven composite: evaluates any paint kind at
// pixel centers and composites under any CompOp with per-pixel
// coverage from buffer(3), mirroring scalar fillPolys. kind:
// 0 solid, 1 linear, 2 radial, 3 box, 4 pattern (flags bit 3 selects
// bilinear). Payload `w` packs each paint's params as documented on
// `shadeOver`; `mapA/mapB/mapT` pack the paint's device-to-user map
// (`q.x = dot(mapA,pc)+mapT.x`, `q.y = dot(mapB,pc)+mapT.y`) so
// transformed paints sample in user space like scalar `sample`.
// Blend helpers mirror `blendMsl` (kept in sync by the M4/M11 tests).
struct ShadeU {
  uint kind;
  uint op;
  float alpha;
  float _p;
  float4 w0; float4 w1; float4 w2; float4 w3;
  float2 mapA; float2 mapB; float2 mapT;
};
float4 sheval(uint2 gid, ShadeU u,
              texture2d<float, access::read> img) {
  float2 pc = float2(gid) + 0.5;
  float2 pu = float2(dot(u.mapA, pc) + u.mapT.x,
                     dot(u.mapB, pc) + u.mapT.y);
  switch (u.kind) {
    case 0: return u.w0;
    case 1: {
      float2 d = u.w0.zw - u.w0.xy;
      float len2 = dot(d, d);
      float t = 0.0;
      if (len2 > 1e-12) t = dot(pu - u.w0.xy, d) / len2;
      return mix(u.w1, u.w2, clamp(t, 0.0, 1.0));
    }
    case 2: {
      float dist = length(pu - u.w0.xy);
      float f = max(1.0, u.w0.w - u.w0.z);
      float t = (dist - u.w0.z) / f;
      return mix(u.w1, u.w2, clamp(t, 0.0, 1.0));
    }
    case 3: {
      float2 p = pu - u.w0.xy;
      float2 q = abs(p) - (u.w0.zw - u.w1.x);
      float sd = min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - u.w1.x;
      float f = max(1.0, u.w1.y);
      float t = (sd + f * 0.5) / f;
      return mix(u.w2, u.w3, clamp(t, 0.0, 1.0));
    }
    default: {
      float2 q = pu - u.w0.xy;
      float ca = cos(u.w2.x);
      float sa = sin(u.w2.x);
      float uu = (ca * q.x + sa * q.y) / u.w0.z;
      float vv = (-sa * q.x + ca * q.y) / u.w0.w;
      uint flags = uint(u.w3.z);
      if ((flags & 4u) != 0u) vv = 1.0 - vv;
      int W = int(u.w3.x);
      int H = int(u.w3.y);
      float4 t;
      if ((flags & 8u) != 0u) {
        float fx = uu * float(W) - 0.5;
        float fy = vv * float(H) - 0.5;
        int x0 = int(floor(fx));
        int y0 = int(floor(fy));
        float tx = clamp(fx - float(x0), 0.0, 1.0);
        float ty = clamp(fy - float(y0), 0.0, 1.0);
        float4 acc = float4(0.0);
        for (int j = 0; j <= 1; j++) {
          for (int i = 0; i <= 1; i++) {
            int xi = x0 + i;
            int yi = y0 + j;
            if ((flags & 1u) != 0u) {
              xi = ((xi % W) + W) % W;
            } else {
              xi = clamp(xi, 0, W - 1);
            }
            if ((flags & 2u) != 0u) {
              yi = ((yi % H) + H) % H;
            } else {
              yi = clamp(yi, 0, H - 1);
            }
            float4 s = img.read(uint2(uint(xi), uint(yi)));
            float w = (i == 0 ? 1.0 - tx : tx) *
                      (j == 0 ? 1.0 - ty : ty);
            acc += float4(s.rgb * s.a, s.a) * w;
          }
        }
        if (acc.a > 1e-6) t = float4(acc.rgb / acc.a, acc.a);
        else t = float4(0.0);
      } else {
        int xi = int(floor(uu * float(W)));
        int yi = int(floor(vv * float(H)));
        if ((flags & 1u) != 0u) {
          xi = ((xi % W) + W) % W;
        } else {
          xi = clamp(xi, 0, W - 1);
        }
        if ((flags & 2u) != 0u) {
          yi = ((yi % H) + H) % H;
        } else {
          yi = clamp(yi, 0, H - 1);
        }
        t = img.read(uint2(uint(xi), uint(yi)));
      }
      return float4(t.rgb * u.w1.rgb, t.a * u.w1.a);
    }
  }
}
float mblend(uint op, float cs, float cb) {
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
float mlum(float3 c) { return 0.3 * c.r + 0.59 * c.g + 0.11 * c.b; }
float3 mclip(float3 c) {
  float l = mlum(c);
  float n = min(c.r, min(c.g, c.b));
  float x = max(c.r, max(c.g, c.b));
  float3 r = c;
  if (n < 0.0) r = l + ((c - l) * l / (l - n));
  if (x > 1.0) r = l + ((r - l) * (1.0 - l) / (x - l));
  return r;
}
float3 msetlum(float3 c, float l) {
  float d = l - mlum(c);
  return mclip(c + d);
}
float msat(float3 c) {
  return max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b));
}
float3 msetsat(float3 c, float s) {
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
kernel void shade(device uchar4 *io [[buffer(0)]],
                  constant ShadeU &u [[buffer(1)]],
                  constant uint4 &dims [[buffer(2)]],
                  device float *cov [[buffer(3)]],
                  texture2d<float, access::read> img [[texture(0)]],
                  uint2 gid [[thread_position_in_grid]]) {
  uint2 xy = gid + uint2(dims.z, dims.w);
  if (xy.x >= dims.x || xy.y >= dims.y) return;
  uint i = xy.y * dims.x + xy.x;
  float c = cov[i];
  if (c <= 0.0) return;
  float4 src = sheval(xy, u, img);
  float4 dd = float4(io[i]) * (1.0 / 255.0);
  float sa = clamp(src.a * u.alpha, 0.0, 1.0) * clamp(c, 0.0, 1.0);
  if (u.op == 0u) {
    if (sa <= 0.0) return;
    float inv = 1.0 - sa;
    float3 rgb = src.rgb * sa + dd.rgb * inv;
    float a = sa + dd.a * inv;
    io[i] = uchar4(saturate(float4(rgb, a)) * 255.0 + 0.5);
    return;
  }
  float3 sr3 = src.rgb;
  float3 csr = sr3 * sa;
  float3 cdr = dd.rgb * dd.a;
  float da = dd.a;
  float3 cor;
  float ao;
  switch (u.op) {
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
      float3 br = float3(mblend(u.op, sr3.r, dd.r),
                         mblend(u.op, sr3.g, dd.g),
                         mblend(u.op, sr3.b, dd.b));
      if (u.op >= 22u) {
        float3 sc = sr3;
        float3 dc = dd.rgb;
        if (u.op == 22u) {
          br = msetlum(msetsat(sc, msat(dc)), mlum(dc));
        } else if (u.op == 23u) {
          br = msetlum(msetsat(dc, msat(sc)), mlum(dc));
        } else if (u.op == 24u) {
          br = msetlum(sc, mlum(dc));
        } else {
          br = msetlum(dc, mlum(sc));
        }
      }
      cor = (1.0 - da) * sa * sr3 + (1.0 - sa) * da * dd.rgb + sa * da * br;
      ao = sa + da * (1.0 - sa);
      break;
    }
  }
  uchar4 res;
  if (ao <= 1e-6) {
    res = uchar4(0, 0, 0, 0);
  } else {
    res = uchar4(saturate(float4(cor / ao, ao)) * 255.0 + 0.5);
  }
  io[i] = res;
}
