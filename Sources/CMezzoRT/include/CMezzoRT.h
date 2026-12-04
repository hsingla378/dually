#ifndef CMEZZORT_H
#define CMEZZORT_H

#include <stdint.h>
#include <string.h>
#include <stdatomic.h>

// Real-time safe atomic helpers. Storage is plain uint32_t / uint64_t owned by Swift
// (allocated once, never on the audio thread); access always goes through these
// functions so every load/store is a proper C11 atomic operation.

static inline float mz_load_float(const uint32_t *p) {
    uint32_t bits = atomic_load_explicit((const _Atomic uint32_t *)p, memory_order_relaxed);
    float f; memcpy(&f, &bits, sizeof f); return f;
}
static inline void mz_store_float(uint32_t *p, float f) {
    uint32_t bits; memcpy(&bits, &f, sizeof bits);
    atomic_store_explicit((_Atomic uint32_t *)p, bits, memory_order_relaxed);
}
static inline double mz_load_double(const uint64_t *p) {
    uint64_t bits = atomic_load_explicit((const _Atomic uint64_t *)p, memory_order_relaxed);
    double d; memcpy(&d, &bits, sizeof d); return d;
}
static inline void mz_store_double(uint64_t *p, double d) {
    uint64_t bits; memcpy(&bits, &d, sizeof bits);
    atomic_store_explicit((_Atomic uint64_t *)p, bits, memory_order_relaxed);
}
static inline uint32_t mz_load_u32(const uint32_t *p) {
    return atomic_load_explicit((const _Atomic uint32_t *)p, memory_order_acquire);
}
static inline void mz_store_u32(uint32_t *p, uint32_t v) {
    atomic_store_explicit((_Atomic uint32_t *)p, v, memory_order_release);
}
static inline uint64_t mz_load_u64(const uint64_t *p) {
    return atomic_load_explicit((const _Atomic uint64_t *)p, memory_order_relaxed);
}
static inline void mz_store_u64(uint64_t *p, uint64_t v) {
    atomic_store_explicit((_Atomic uint64_t *)p, v, memory_order_relaxed);
}
static inline uint64_t mz_add_u64(uint64_t *p, uint64_t v) {
    return atomic_fetch_add_explicit((_Atomic uint64_t *)p, v, memory_order_relaxed);
}
/// Atomically replaces the float and returns the previous value (used by meters: reader takes & resets peak).
static inline float mz_exchange_float(uint32_t *p, float f) {
    uint32_t bits; memcpy(&bits, &f, sizeof bits);
    uint32_t old = atomic_exchange_explicit((_Atomic uint32_t *)p, bits, memory_order_relaxed);
    float o; memcpy(&o, &old, sizeof o); return o;
}
/// Raises the stored float to max(current, f) with a CAS loop (single writer in practice, so it never spins).
static inline void mz_max_float(uint32_t *p, float f) {
    uint32_t cur = atomic_load_explicit((_Atomic uint32_t *)p, memory_order_relaxed);
    for (;;) {
        float c; memcpy(&c, &cur, sizeof c);
        if (!(f > c)) return;
        uint32_t nb; memcpy(&nb, &f, sizeof nb);
        if (atomic_compare_exchange_weak_explicit((_Atomic uint32_t *)p, &cur, nb,
                                                  memory_order_relaxed, memory_order_relaxed)) return;
    }
}

// ---------------------------------------------------------------------------------------------
// Seqlock: one non-real-time writer publishes a POD parameter block; the real-time reader copies
// it without ever blocking. If a write is in progress the reader simply keeps its previous copy.

static inline void mz_seq_write(uint32_t *seq, void *dst, const void *src, size_t n) {
    uint32_t s = atomic_load_explicit((_Atomic uint32_t *)seq, memory_order_relaxed);
    atomic_store_explicit((_Atomic uint32_t *)seq, s + 1, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);
    memcpy(dst, src, n);
    atomic_store_explicit((_Atomic uint32_t *)seq, s + 2, memory_order_release);
}

/// Copies the block if a consistent version newer than *last_seen is available. Returns 1 on copy.
static inline int mz_seq_read(const uint32_t *seq, uint32_t *last_seen, void *dst, const void *src, size_t n) {
    uint32_t s1 = atomic_load_explicit((const _Atomic uint32_t *)seq, memory_order_acquire);
    if ((s1 & 1u) || s1 == *last_seen) return 0;
    memcpy(dst, src, n);
    atomic_thread_fence(memory_order_acquire);
    uint32_t s2 = atomic_load_explicit((const _Atomic uint32_t *)seq, memory_order_relaxed);
    if (s1 != s2) return 0;
    *last_seen = s1;
    return 1;
}

// ---------------------------------------------------------------------------------------------
// Parameter block for one processing chain (one app, device or system pipeline).

#define MZ_MAX_BANDS 32  // app + device + system EQ layers (10 bands each) fit with room to spare

typedef enum {
    MZ_FILTER_PEAK = 0,
    MZ_FILTER_LOW_SHELF = 1,
    MZ_FILTER_HIGH_SHELF = 2,
    MZ_FILTER_LOW_PASS = 3,
    MZ_FILTER_HIGH_PASS = 4,
    MZ_FILTER_NOTCH = 5,
    MZ_FILTER_BAND_PASS = 6
} mz_filter_type;

typedef struct {
    int32_t type;      // mz_filter_type
    int32_t enabled;
    float frequency;   // Hz
    float gain_db;     // peak / shelf gain
    float q;           // quality (or shelf slope for shelves)
} mz_band;

typedef struct {
    float gain;              // linear output gain, 0 ... 4 (0 dB = 1)
    int32_t muted;
    float preamp_db;         // applied before the EQ
    float balance;           // -1 (left) ... +1 (right)
    int32_t mono;
    int32_t swap_channels;
    int32_t eq_enabled;
    int32_t band_count;
    mz_band bands[MZ_MAX_BANDS];
    int32_t limiter_enabled;
    float limiter_ceiling_db;  // e.g. -0.5
    // Dynamics (night mode / loudness / voice clarity). Disabled when compressor_enabled == 0.
    int32_t compressor_enabled;
    float comp_threshold_db;
    float comp_ratio;
    float comp_attack_ms;
    float comp_release_ms;
    float comp_makeup_db;
    // Loudness normalisation (slow K-weighted AGC). Disabled when agc_enabled == 0.
    int32_t agc_enabled;
    float agc_target_db;       // target short-term loudness, e.g. -18 (LUFS-like)
    float agc_max_gain_db;     // maximum boost, e.g. 12
    // Stereo width: 1 = unchanged, 0 = mono, >1 wider (mid/side).
    float stereo_width;
    int32_t bypass;            // A/B: 1 = everything except gain/mute bypassed
} mz_chain_params;

#endif
