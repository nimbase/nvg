// Minimal Metal bridge with a plain C ABI (MRC, no ARC assumptions).
//
// Device selection uses MTLCopyAllDevices()[0]: MTLCreateSystemDefaultDevice
// returns nil on some discrete-GPU configurations where enumeration works.
// GPU writes land in a Shared MTLBuffer (compute path); render-target
// texture writes are not used here (see nvg/metal.nim notes).
#ifndef NVG_METAL_BRIDGE_H
#define NVG_METAL_BRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

// Pipeline slots (index into the context's pipeline table).
#define NVGMTL_SLOTS 27

// Buffer slots: 0 = pixels (RGBA8 bytes), 1 = aux (float32 coverage
// or byte scratch), 2 = spare (e.g. unsharp original).
#define NVGMTL_NBUFS 3

// Number of Metal devices, or 0 when Metal is unavailable.
int nvgmtl_device_count(void);

// Opaque context (+1 owned). NULL when no device, bad size, or no buffer.
void *nvgmtl_create(int w, int h);
void nvgmtl_destroy(void *ctx);

// Compile `name` from MSL `src` into `slot` (0..SLOTS-1). 0 on success,
// negative error code otherwise.
int nvgmtl_build(void *ctx, int slot, const char *src, int srclen,
  const char *name, int namelen);

// Dispatch `slot` over w*h threads; `params` (paramslen bytes, may be
// NULL with 0) is visible as buffer(1), dims + origin as buffer(2).
// Synchronous: the previous async dispatch is waited out first.
void nvgmtl_fill(void *ctx, int slot, const void *params, int paramslen);

// Rect-scoped twin: dispatches only rw*rh threads at device offset
// (ox, oy); kernels add the origin to their thread id (dims.zw carry
// it, so only origin-aware kernels can use this). Empty or
// out-of-range rects are a no-op. Synchronous like `nvgmtl_fill`.
void nvgmtl_fill_at(void *ctx, int slot, const void *params,
  int paramslen, int ox, int oy, int rw, int rh);

// Async twin of `nvgmtl_fill`: waits out the previous dispatch, then
// commits without waiting and returns immediately, retaining the
// command buffer as inflight. At most one dispatch is outstanding;
// every other bridge entry syncs it first, so only an explicit result
// read needs `nvgmtl_sync` beforehand (readbacks sync internally, so
// even those are safe — sync-then-read only matters for batching
// protocols that skip the readback).
void nvgmtl_fill_async(void *ctx, int slot, const void *params,
  int paramslen);

// Async rect-scoped twin (`fill_at` dispatch, `fill_async` waiting).
// Empty or out-of-range rects are a no-op.
void nvgmtl_fill_async_at(void *ctx, int slot, const void *params,
  int paramslen, int ox, int oy, int rw, int rh);

// Wait out the outstanding async dispatch, if any. No-op when idle.
void nvgmtl_sync(void *ctx);

// Create/replace the pattern texture from straight RGBA8 bytes
// (Shared storage, CPU-uploaded; GPU texture reads are the tested
// path, GPU texture writes are not used). 0 on success.
int nvgmtl_pattern(void *ctx, const unsigned char *px, int w, int h);

// Copy buffer `srcSlot` into `dstSlot` (full-size blit).
// No-op on NULL or bad slots.
void nvgmtl_copy(void *ctx, int dstSlot, int srcSlot);

// Copy a full w*h*4-byte image into buffer `slot` (0 pixels, 1 aux).
// No-op on NULL or bad slot.
void nvgmtl_upload(void *ctx, int slot, const unsigned char *src);

// Zero a whole buffer slot (Shared storage: CPU-side memset, no
// dispatch). Rect uploads only refresh the bbox, so stale coverage
// from an earlier draw must be cleared this way first.
void nvgmtl_zero(void *ctx, int slot);

// Copy rect rows (x, y, rw, rh; 4 bytes/px) between a full-frame image
// `frameW` pixels wide and a buffer slot. Upload reads `src`,
// readback writes `dst` in place; rows outside the rect are untouched.
// No-op on NULL, bad slots, or rects outside the frame.
void nvgmtl_upload_rect(void *ctx, int slot, const unsigned char *src,
  int frameW, int x, int y, int rw, int rh);
void nvgmtl_readback_rect(void *ctx, int slot, unsigned char *dst,
  int frameW, int x, int y, int rw, int rh);

// Copy buffer `slot` out into dst (must hold w*h*4 bytes).
// No-op on NULL or bad slot.
void nvgmtl_readback(void *ctx, int slot, unsigned char *dst);

// Device name into dst (NUL-terminated, truncated to cap). Returns length.
int nvgmtl_device_name(void *ctx, char *dst, int cap);

#ifdef __cplusplus
}
#endif

#endif
