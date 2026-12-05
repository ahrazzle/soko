/* SPDX-License-Identifier: Apache-2.0 */
/*
 * Standalone C11 Scalar & AVX2 Micro-Kernel for `Packed24` Base-3 (3^5 = 243) Ternary GEMV.
 *
 * Verifies:
 *   1. Exhaustive 243-code bijection (`{-1, 0, +1}^5 <-> 0..242`) and exact fixed-point
 *      reciprocal base-3 multipliers (`21846, 7282, 2428, 810` >> 16) across all `0..242`.
 *   2. Fail-closed rejection (`rc = -1` on all 13 reserved sentinel bytes `243..255` and 2-bit
 *      reserved digit `3`, `rc = -3` on nonzero tail-padding trits, `rc = -5` on `cols > 16777215`
 *      signed-`int32_t` overflow guard) across ALL scalar LUT and AVX2 kernels.
 *      Note: on any `rc != 0` failure return, `y_out` contents are unspecified/indeterminate.
 *   3. Exact 0-bit integer GEMV parity across 15 SplitMix64-seeded ternary matrices (aligned and
 *      unaligned column widths) plus `rows=0`/`cols=0` edge cases comparing all 5 kernels:
 *        (a) Unpacked `int8_t` scalar reference (`8.00` bits/trit),
 *        (b) Matched 2-bit/trit SIMD-interleaved baseline (`2.00` bits/trit, AVX2 + scalar),
 *        (c) Matched 2-bit/trit row-major L1-tiled 256-entry Activation-LUT (`2.00` bits/trit),
 *        (d) Canonical row-major `Packed24` L1-tiled 243-entry Activation-LUT (`1.60` bits/trit),
 *        (e) SIMD-interleaved `Packed24` AVX2 Radix-9 `vpshufb` + `vpmaddubsw` (`1.60` bits/trit).
 *   4. Cross-language bit-for-bit C11 <-> Python golden parity (`--dump-golden` + FIPS-180-4
 *      SHA-256 over 7 deterministic edge cases including `N % 5 != 0`, `N % 128 != 0`, `x = -128`,
 *      `rows=0`, `cols=0`, and all 13 sentinel rejections `243..255`).
 *   5. Fair, mutually-aligned benchmark (`cols = 4096, 5120, 6400, 11008`, including exact
 *      `lcm(160, 128) = 640` multiples `5120` & `6400`) in BOTH L3-resident and DRAM-streaming
 *      regimes (`> 24 MiB` L3), reporting exact `-20.0%` (`4:5`) weight-byte reduction and honest
 *      empirical single-core AVX2 & matched-LUT scalar ratios.
 */

#define _POSIX_C_SOURCE 200809L

#include <inttypes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#if defined(__AVX2__)
#include <immintrin.h>
#endif

#define PACKED24_VALID_CODES 243u
#define PACKED24_TILE_BLOCKS 32u
#define PACKED24_SUPERBLOCK_TRITS 160u
/* Exact int32_t non-overflow column bound for |x_i| <= 128: floor(2147483647 / 128) = 16777215 */
#define PACKED24_MAX_SAFE_COLS 16777215u

static int8_t g_dec5_trits[256][5];
static uint8_t g_enc5_lut[3][3][3][3][3];
static int8_t g_dec4_2bit[256][4];
static uint8_t g_dec4_2bit_bad[256];

static int fail_closed(const char *code, const char *detail) {
    fprintf(stderr, "FATAL [%s]: %s\n", code, detail);
    return 2;
}

static uint64_t splitmix64_next(uint64_t *state) {
    uint64_t z = (*state += UINT64_C(0x9E3779B97F4A7C15));
    z = (z ^ (z >> 30)) * UINT64_C(0xBF58476D1CE4E5B9);
    z = (z ^ (z >> 27)) * UINT64_C(0x94D049BB133111EB);
    return z ^ (z >> 31);
}

static int monotonic_ns_checked(uint64_t *out_ns) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0 || ts.tv_sec < 0 || ts.tv_nsec < 0) {
        return -1;
    }
    *out_ns = (uint64_t)ts.tv_sec * UINT64_C(1000000000) + (uint64_t)ts.tv_nsec;
    return 0;
}

/* ============================================================================
 * Minimal Self-Contained FIPS-180-4 SHA-256 (for C11 <-> Python Golden Parity)
 * ============================================================================ */

typedef struct {
    uint32_t h[8];
    uint64_t bit_len;
    uint8_t buf[64];
    size_t buf_len;
} Sha256Ctx;

static uint32_t rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

static void sha256_compress(Sha256Ctx *ctx, const uint8_t block[64]) {
    static const uint32_t k[64] = {
        0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
        0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u, 0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
        0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
        0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
        0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u, 0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
        0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
        0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
        0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u, 0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
    };
    uint32_t w[64];
    for (int i = 0; i < 16; ++i) {
        w[i] = ((uint32_t)block[i * 4 + 0] << 24) |
               ((uint32_t)block[i * 4 + 1] << 16) |
               ((uint32_t)block[i * 4 + 2] << 8)  |
               ((uint32_t)block[i * 4 + 3]);
    }
    for (int i = 16; i < 64; ++i) {
        const uint32_t s0 = rotr32(w[i - 15], 7u) ^ rotr32(w[i - 15], 18u) ^ (w[i - 15] >> 3);
        const uint32_t s1 = rotr32(w[i - 2], 17u) ^ rotr32(w[i - 2], 19u) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = ctx->h[0], b = ctx->h[1], c = ctx->h[2], d = ctx->h[3];
    uint32_t e = ctx->h[4], f = ctx->h[5], g = ctx->h[6], h = ctx->h[7];
    for (int i = 0; i < 64; ++i) {
        const uint32_t s1 = rotr32(e, 6u) ^ rotr32(e, 11u) ^ rotr32(e, 25u);
        const uint32_t ch = (e & f) ^ ((~e) & g);
        const uint32_t t1 = h + s1 + ch + k[i] + w[i];
        const uint32_t s0 = rotr32(a, 2u) ^ rotr32(a, 13u) ^ rotr32(a, 22u);
        const uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        const uint32_t t2 = s0 + maj;
        h = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    ctx->h[0] += a; ctx->h[1] += b; ctx->h[2] += c; ctx->h[3] += d;
    ctx->h[4] += e; ctx->h[5] += f; ctx->h[6] += g; ctx->h[7] += h;
}

static void sha256_init(Sha256Ctx *ctx) {
    ctx->h[0] = 0x6a09e667u; ctx->h[1] = 0xbb67ae85u;
    ctx->h[2] = 0x3c6ef372u; ctx->h[3] = 0xa54ff53au;
    ctx->h[4] = 0x510e527fu; ctx->h[5] = 0x9b05688cu;
    ctx->h[6] = 0x1f83d9abu; ctx->h[7] = 0x5be0cd19u;
    ctx->bit_len = 0;
    ctx->buf_len = 0;
}

static void sha256_update(Sha256Ctx *ctx, const void *data, size_t len) {
    const uint8_t *p = (const uint8_t *)data;
    for (size_t i = 0; i < len; ++i) {
        ctx->buf[ctx->buf_len++] = p[i];
        if (ctx->buf_len == 64u) {
            sha256_compress(ctx, ctx->buf);
            ctx->bit_len += 512u;
            ctx->buf_len = 0;
        }
    }
}

static void sha256_update_str(Sha256Ctx *ctx, const char *s) {
    sha256_update(ctx, s, strlen(s));
}

static void sha256_final_hex(Sha256Ctx *ctx, char out_hex[65]) {
    ctx->bit_len += (uint64_t)ctx->buf_len * 8u;
    ctx->buf[ctx->buf_len++] = 0x80u;
    if (ctx->buf_len > 56u) {
        while (ctx->buf_len < 64u) {
            ctx->buf[ctx->buf_len++] = 0;
        }
        sha256_compress(ctx, ctx->buf);
        ctx->buf_len = 0;
    }
    while (ctx->buf_len < 56u) {
        ctx->buf[ctx->buf_len++] = 0;
    }
    for (int i = 7; i >= 0; --i) {
        ctx->buf[ctx->buf_len++] = (uint8_t)((ctx->bit_len >> (i * 8)) & 0xFFu);
    }
    sha256_compress(ctx, ctx->buf);
    static const char hex_chars[17] = "0123456789abcdef";
    for (int i = 0; i < 8; ++i) {
        for (int n = 7; n >= 0; --n) {
            out_hex[i * 8 + (7 - n)] = hex_chars[(ctx->h[i] >> (n * 4)) & 0xFu];
        }
    }
    out_hex[64] = '\0';
}

/* ============================================================================
 * Codec Tables & Matrix Packers (`Packed24` + Matched 2-Bit)
 * ============================================================================ */

static void init_packed24_tables(void) {
    memset(g_dec5_trits, 0, sizeof(g_dec5_trits));
    memset(g_enc5_lut, 0xFF, sizeof(g_enc5_lut));
    for (uint32_t code = 0; code < PACKED24_VALID_CODES; ++code) {
        uint32_t q = code;
        int d[5];
        for (int k = 0; k < 5; ++k) {
            d[k] = (int)(q % 3u);
            q /= 3u;
            g_dec5_trits[code][k] = (int8_t)(d[k] - 1);
        }
        g_enc5_lut[d[0]][d[1]][d[2]][d[3]][d[4]] = (uint8_t)code;
    }
    for (uint32_t b = 0; b < 256u; ++b) {
        uint8_t bad = 0;
        for (int k = 0; k < 4; ++k) {
            const uint8_t d = (uint8_t)((b >> (2u * (uint32_t)k)) & 3u);
            if (d == 3u) {
                bad = 1u;
                g_dec4_2bit[b][k] = 0;
            } else {
                g_dec4_2bit[b][k] = (int8_t)((int)d - 1);
            }
        }
        g_dec4_2bit_bad[b] = bad;
    }
}

static int pack5_checked(int8_t t0, int8_t t1, int8_t t2, int8_t t3, int8_t t4, uint8_t *out_byte) {
    const int8_t ts[5] = {t0, t1, t2, t3, t4};
    int d[5];
    for (int k = 0; k < 5; ++k) {
        if (ts[k] < -1 || ts[k] > 1) {
            return -2; /* ERR_NON_TERNARY_WEIGHT */
        }
        d[k] = (int)ts[k] + 1;
    }
    *out_byte = g_enc5_lut[d[0]][d[1]][d[2]][d[3]][d[4]];
    return (*out_byte < PACKED24_VALID_CODES) ? 0 : -2;
}

static size_t packed24_row_bytes(size_t cols) {
    return (cols + 4u) / 5u;
}

static size_t twobit_row_bytes(size_t cols) {
    return (cols + 3u) / 4u;
}

/* Pack rows x cols ternary weights {-1, 0, +1} into canonical row-major Packed24 (5 trits/byte). */
static int pack_matrix_packed24_rowmajor(
    const int8_t *weights,
    size_t rows,
    size_t cols,
    uint8_t *packed_out
) {
    const size_t rbytes = packed24_row_bytes(cols);
    for (size_t r = 0; r < rows; ++r) {
        const int8_t *wrow = weights + r * cols;
        uint8_t *prow = packed_out + r * rbytes;
        for (size_t blk = 0; blk < rbytes; ++blk) {
            const size_t base = blk * 5u;
            const int8_t t0 = (base + 0u < cols) ? wrow[base + 0u] : 0;
            const int8_t t1 = (base + 1u < cols) ? wrow[base + 1u] : 0;
            const int8_t t2 = (base + 2u < cols) ? wrow[base + 2u] : 0;
            const int8_t t3 = (base + 3u < cols) ? wrow[base + 3u] : 0;
            const int8_t t4 = (base + 4u < cols) ? wrow[base + 4u] : 0;
            const int rc = pack5_checked(t0, t1, t2, t3, t4, &prow[blk]);
            if (rc != 0) {
                return rc;
            }
        }
    }
    return 0;
}

/* Pack rows x cols ternary weights into canonical row-major 2-bit/trit (4 trits/byte). */
static int pack_matrix_twobit_rowmajor(
    const int8_t *weights,
    size_t rows,
    size_t cols,
    uint8_t *packed_out
) {
    const size_t rbytes = twobit_row_bytes(cols);
    for (size_t r = 0; r < rows; ++r) {
        const int8_t *wrow = weights + r * cols;
        uint8_t *prow = packed_out + r * rbytes;
        for (size_t blk = 0; blk < rbytes; ++blk) {
            const size_t base = blk * 4u;
            uint8_t b = 0;
            for (size_t k = 0; k < 4u; ++k) {
                const int8_t w = (base + k < cols) ? wrow[base + k] : 0;
                if (w < -1 || w > 1) {
                    return -2;
                }
                b = (uint8_t)(b | ((uint8_t)(w + 1) << (2u * k)));
            }
            prow[blk] = b;
        }
    }
    return 0;
}

static size_t packed24_interleaved_row_bytes(size_t cols) {
    const size_t full_sb = cols / PACKED24_SUPERBLOCK_TRITS;
    const size_t rem = cols % PACKED24_SUPERBLOCK_TRITS;
    return full_sb * 32u + packed24_row_bytes(rem);
}

static int pack_matrix_packed24_simd(
    const int8_t *weights,
    size_t rows,
    size_t cols,
    uint8_t *packed_out
) {
    const size_t full_sb = cols / PACKED24_SUPERBLOCK_TRITS;
    const size_t rem = cols % PACKED24_SUPERBLOCK_TRITS;
    const size_t tail_bytes = packed24_row_bytes(rem);
    const size_t stride = full_sb * 32u + tail_bytes;

    for (size_t r = 0; r < rows; ++r) {
        const int8_t *wrow = weights + r * cols;
        uint8_t *prow = packed_out + r * stride;
        for (size_t sb = 0; sb < full_sb; ++sb) {
            const size_t base = sb * PACKED24_SUPERBLOCK_TRITS;
            uint8_t *sbp = prow + sb * 32u;
            for (size_t lane = 0; lane < 32u; ++lane) {
                const int rc = pack5_checked(
                    wrow[base + lane + 0u],
                    wrow[base + lane + 32u],
                    wrow[base + lane + 64u],
                    wrow[base + lane + 96u],
                    wrow[base + lane + 128u],
                    &sbp[lane]
                );
                if (rc != 0) {
                    return rc;
                }
            }
        }
        const size_t tail_col0 = full_sb * PACKED24_SUPERBLOCK_TRITS;
        uint8_t *tptr = prow + full_sb * 32u;
        for (size_t blk = 0; blk < tail_bytes; ++blk) {
            const size_t base = tail_col0 + blk * 5u;
            const int8_t t0 = (base + 0u < cols) ? wrow[base + 0u] : 0;
            const int8_t t1 = (base + 1u < cols) ? wrow[base + 1u] : 0;
            const int8_t t2 = (base + 2u < cols) ? wrow[base + 2u] : 0;
            const int8_t t3 = (base + 3u < cols) ? wrow[base + 3u] : 0;
            const int8_t t4 = (base + 4u < cols) ? wrow[base + 4u] : 0;
            const int rc = pack5_checked(t0, t1, t2, t3, t4, &tptr[blk]);
            if (rc != 0) {
                return rc;
            }
        }
    }
    return 0;
}

static size_t twobit_interleaved_row_bytes(size_t cols) {
    const size_t full_sb = cols / 128u;
    const size_t rem = cols % 128u;
    return full_sb * 32u + twobit_row_bytes(rem);
}

static int pack_matrix_twobit_simd(
    const int8_t *weights,
    size_t rows,
    size_t cols,
    uint8_t *packed_out
) {
    const size_t full_sb = cols / 128u;
    const size_t rem = cols % 128u;
    const size_t tail_bytes = twobit_row_bytes(rem);
    const size_t stride = full_sb * 32u + tail_bytes;

    for (size_t r = 0; r < rows; ++r) {
        const int8_t *wrow = weights + r * cols;
        uint8_t *prow = packed_out + r * stride;
        for (size_t sb = 0; sb < full_sb; ++sb) {
            const size_t base = sb * 128u;
            uint8_t *sbp = prow + sb * 32u;
            for (size_t lane = 0; lane < 32u; ++lane) {
                uint8_t b = 0;
                for (size_t k = 0; k < 4u; ++k) {
                    const int8_t w = wrow[base + k * 32u + lane];
                    if (w < -1 || w > 1) {
                        return -2;
                    }
                    b = (uint8_t)(b | ((uint8_t)(w + 1) << (2u * k)));
                }
                sbp[lane] = b;
            }
        }
        const size_t tail_col0 = full_sb * 128u;
        uint8_t *tptr = prow + full_sb * 32u;
        for (size_t blk = 0; blk < tail_bytes; ++blk) {
            const size_t base = tail_col0 + blk * 4u;
            uint8_t b = 0;
            for (size_t k = 0; k < 4u; ++k) {
                const int8_t w = (base + k < cols) ? wrow[base + k] : 0;
                if (w < -1 || w > 1) {
                    return -2;
                }
                b = (uint8_t)(b | ((uint8_t)(w + 1) << (2u * k)));
            }
            tptr[blk] = b;
        }
    }
    return 0;
}

/* ============================================================================
 * Kernel 0: Exact Naive Unpacked Reference (`int8_t` weights x `int8_t` act -> `int32_t`)
 * ============================================================================ */
static int gemv_naive_ref_i8(
    const int8_t *weights,
    const int8_t *x,
    size_t rows,
    size_t cols,
    int32_t *y_out
) {
    if (cols > PACKED24_MAX_SAFE_COLS) {
        return -5; /* ERR_INT32_COL_BOUND */
    }
    for (size_t r = 0; r < rows; ++r) {
        const int8_t *wrow = weights + r * cols;
        int32_t acc = 0;
        for (size_t c = 0; c < cols; ++c) {
            const int8_t w = wrow[c];
            if (w < -1 || w > 1) {
                return -2;
            }
            acc += (int32_t)w * (int32_t)x[c];
        }
        y_out[r] = acc;
    }
    return 0;
}

/* ============================================================================
 * Kernel 1: Matched 2-Bit/Trit SIMD Baseline (`2.00` bits/trit, AVX2 + Scalar)
 * Note: `v_bad` is checked per row BEFORE tail-pad validation so `-1` is never masked by `-3`.
 * On any `rc != 0`, `y_out` contents are indeterminate.
 * ============================================================================ */
static int gemv_twobit_baseline_i8(
    const uint8_t *packed_2bit,
    const int8_t *x,
    size_t rows,
    size_t cols,
    int32_t *y_out
) {
    if (cols > PACKED24_MAX_SAFE_COLS) {
        return -5;
    }
    const size_t full_sb = cols / 128u;
    const size_t rem = cols % 128u;
    const size_t tail_bytes = twobit_row_bytes(rem);
    const size_t stride = full_sb * 32u + tail_bytes;

#if defined(__AVX2__)
    uint8_t *x_abs = (uint8_t *)malloc(cols > 0u ? cols : 1u);
    if (!x_abs) {
        return -4;
    }
    for (size_t c = 0; c < cols; ++c) {
        const int v = (int)x[c];
        x_abs[c] = (uint8_t)(v < 0 ? -v : v);
    }
    const __m256i v_mask2 = _mm256_set1_epi8(0x03);
    const __m256i v_one8  = _mm256_set1_epi8(1);
    const __m256i v_three = _mm256_set1_epi8(3);
    const __m256i v_ones16 = _mm256_set1_epi16(1);
#endif

    for (size_t r = 0; r < rows; ++r) {
        const uint8_t *prow = packed_2bit + r * stride;
        int32_t acc = 0;

#if defined(__AVX2__)
        __m256i v_acc32 = _mm256_setzero_si256();
        __m256i v_row_bad = _mm256_setzero_si256();
        for (size_t sb = 0; sb < full_sb; ++sb) {
            const size_t base = sb * 128u;
            const __m256i vb = _mm256_loadu_si256((const __m256i *)(const void *)(prow + sb * 32u));
            const __m256i d0 = _mm256_and_si256(vb, v_mask2);
            const __m256i d1 = _mm256_and_si256(_mm256_srli_epi16(vb, 2), v_mask2);
            const __m256i d2 = _mm256_and_si256(_mm256_srli_epi16(vb, 4), v_mask2);
            const __m256i d3 = _mm256_and_si256(_mm256_srli_epi16(vb, 6), v_mask2);

            v_row_bad = _mm256_or_si256(v_row_bad, _mm256_cmpeq_epi8(d0, v_three));
            v_row_bad = _mm256_or_si256(v_row_bad, _mm256_cmpeq_epi8(d1, v_three));
            v_row_bad = _mm256_or_si256(v_row_bad, _mm256_cmpeq_epi8(d2, v_three));
            v_row_bad = _mm256_or_si256(v_row_bad, _mm256_cmpeq_epi8(d3, v_three));

            const __m256i t0 = _mm256_sub_epi8(d0, v_one8);
            const __m256i t1 = _mm256_sub_epi8(d1, v_one8);
            const __m256i t2 = _mm256_sub_epi8(d2, v_one8);
            const __m256i t3 = _mm256_sub_epi8(d3, v_one8);

            const __m256i ax0 = _mm256_loadu_si256((const __m256i *)(const void *)(x_abs + base + 0u));
            const __m256i ax1 = _mm256_loadu_si256((const __m256i *)(const void *)(x_abs + base + 32u));
            const __m256i ax2 = _mm256_loadu_si256((const __m256i *)(const void *)(x_abs + base + 64u));
            const __m256i ax3 = _mm256_loadu_si256((const __m256i *)(const void *)(x_abs + base + 96u));

            const __m256i x0 = _mm256_loadu_si256((const __m256i *)(const void *)(x + base + 0u));
            const __m256i x1 = _mm256_loadu_si256((const __m256i *)(const void *)(x + base + 32u));
            const __m256i x2 = _mm256_loadu_si256((const __m256i *)(const void *)(x + base + 64u));
            const __m256i x3 = _mm256_loadu_si256((const __m256i *)(const void *)(x + base + 96u));

            const __m256i p0 = _mm256_maddubs_epi16(ax0, _mm256_sign_epi8(t0, x0));
            const __m256i p1 = _mm256_maddubs_epi16(ax1, _mm256_sign_epi8(t1, x1));
            const __m256i p2 = _mm256_maddubs_epi16(ax2, _mm256_sign_epi8(t2, x2));
            const __m256i p3 = _mm256_maddubs_epi16(ax3, _mm256_sign_epi8(t3, x3));

            const __m256i s01 = _mm256_add_epi16(p0, p1);
            const __m256i s23 = _mm256_add_epi16(p2, p3);
            v_acc32 = _mm256_add_epi32(v_acc32, _mm256_madd_epi16(_mm256_add_epi16(s01, s23), v_ones16));
        }
        if (!_mm256_testz_si256(v_row_bad, v_row_bad)) {
            free(x_abs);
            return -1;
        }
        const __m128i lo128 = _mm256_castsi256_si128(v_acc32);
        const __m128i hi128 = _mm256_extracti128_si256(v_acc32, 1);
        __m128i sum128 = _mm_add_epi32(lo128, hi128);
        sum128 = _mm_add_epi32(sum128, _mm_srli_si128(sum128, 8));
        sum128 = _mm_add_epi32(sum128, _mm_srli_si128(sum128, 4));
        acc += _mm_cvtsi128_si32(sum128);
#else
        for (size_t sb = 0; sb < full_sb; ++sb) {
            const size_t base = sb * 128u;
            const uint8_t *sbp = prow + sb * 32u;
            for (size_t lane = 0; lane < 32u; ++lane) {
                const uint8_t b = sbp[lane];
                for (size_t k = 0; k < 4u; ++k) {
                    const uint8_t d = (uint8_t)((b >> (2u * k)) & 3u);
                    if (d == 3u) {
                        return -1;
                    }
                    acc += (int32_t)((int)d - 1) * (int32_t)x[base + k * 32u + lane];
                }
            }
        }
#endif

        const size_t tail_col0 = full_sb * 128u;
        const uint8_t *tptr = prow + full_sb * 32u;
        for (size_t blk = 0; blk < tail_bytes; ++blk) {
            const size_t base = tail_col0 + blk * 4u;
            const uint8_t b = tptr[blk];
            for (size_t k = 0; k < 4u; ++k) {
                const uint8_t d = (uint8_t)((b >> (2u * k)) & 3u);
                if (d == 3u) {
#if defined(__AVX2__)
                    free(x_abs);
#endif
                    return -1;
                }
                const int tr = (int)d - 1;
                if (base + k < cols) {
                    acc += (int32_t)tr * (int32_t)x[base + k];
                } else if (tr != 0) {
#if defined(__AVX2__)
                    free(x_abs);
#endif
                    return -3;
                }
            }
        }
        y_out[r] = acc;
    }

#if defined(__AVX2__)
    free(x_abs);
#endif
    return 0;
}

/* ============================================================================
 * Kernel 2: Matched Row-Major 2-Bit L1-Tiled 256-Entry Activation-LUT (Scalar Control)
 * (`2.00` bits/trit, 4 trits/byte, identical 4-row unroll & L1-tiled LUT design as Packed24 LUT)
 * ============================================================================ */
static int gemv_twobit_lut_tiled_i8(
    const uint8_t *packed_2bit_rm,
    const int8_t *x,
    size_t rows,
    size_t cols,
    int32_t *y_out
) {
    if (cols > PACKED24_MAX_SAFE_COLS) {
        return -5;
    }
    const size_t rbytes = twobit_row_bytes(cols);
    const size_t tail_rem = cols % 4u;
    int16_t tile_lut[PACKED24_TILE_BLOCKS][256];

    for (size_t r = 0; r < rows; ++r) {
        y_out[r] = 0;
    }

    for (size_t blk0 = 0; blk0 < rbytes; blk0 += PACKED24_TILE_BLOCKS) {
        const size_t tile_len = (blk0 + PACKED24_TILE_BLOCKS <= rbytes)
            ? PACKED24_TILE_BLOCKS
            : (rbytes - blk0);

        for (size_t tb = 0; tb < tile_len; ++tb) {
            const size_t base = (blk0 + tb) * 4u;
            const int16_t x0 = (base + 0u < cols) ? (int16_t)x[base + 0u] : 0;
            const int16_t x1 = (base + 1u < cols) ? (int16_t)x[base + 1u] : 0;
            const int16_t x2 = (base + 2u < cols) ? (int16_t)x[base + 2u] : 0;
            const int16_t x3 = (base + 3u < cols) ? (int16_t)x[base + 3u] : 0;
            for (uint32_t b = 0; b < 256u; ++b) {
                const int8_t *tr = g_dec4_2bit[b];
                tile_lut[tb][b] = (int16_t)(
                    (int16_t)tr[0] * x0 +
                    (int16_t)tr[1] * x1 +
                    (int16_t)tr[2] * x2 +
                    (int16_t)tr[3] * x3
                );
            }
        }

        const bool has_partial_tail = (blk0 + tile_len == rbytes) && (tail_rem != 0u);
        const size_t full_limit = has_partial_tail ? (tile_len - 1u) : tile_len;

        size_t r = 0;
        for (; r + 4u <= rows; r += 4u) {
            const uint8_t *p0 = packed_2bit_rm + (r + 0u) * rbytes + blk0;
            const uint8_t *p1 = packed_2bit_rm + (r + 1u) * rbytes + blk0;
            const uint8_t *p2 = packed_2bit_rm + (r + 2u) * rbytes + blk0;
            const uint8_t *p3 = packed_2bit_rm + (r + 3u) * rbytes + blk0;
            int32_t a0 = y_out[r + 0u];
            int32_t a1 = y_out[r + 1u];
            int32_t a2 = y_out[r + 2u];
            int32_t a3 = y_out[r + 3u];

            for (size_t tb = 0; tb < full_limit; ++tb) {
                const uint8_t c0 = p0[tb];
                const uint8_t c1 = p1[tb];
                const uint8_t c2 = p2[tb];
                const uint8_t c3 = p3[tb];
                if (g_dec4_2bit_bad[c0] || g_dec4_2bit_bad[c1] ||
                    g_dec4_2bit_bad[c2] || g_dec4_2bit_bad[c3]) {
                    return -1;
                }
                const int16_t *lut = tile_lut[tb];
                a0 += (int32_t)lut[c0];
                a1 += (int32_t)lut[c1];
                a2 += (int32_t)lut[c2];
                a3 += (int32_t)lut[c3];
            }
            if (has_partial_tail) {
                const size_t tb = tile_len - 1u;
                const uint8_t cs[4] = {p0[tb], p1[tb], p2[tb], p3[tb]};
                for (int k = 0; k < 4; ++k) {
                    if (g_dec4_2bit_bad[cs[k]]) {
                        return -1;
                    }
                    for (size_t s = tail_rem; s < 4u; ++s) {
                        if (g_dec4_2bit[cs[k]][s] != 0) {
                            return -3;
                        }
                    }
                }
                a0 += (int32_t)tile_lut[tb][cs[0]];
                a1 += (int32_t)tile_lut[tb][cs[1]];
                a2 += (int32_t)tile_lut[tb][cs[2]];
                a3 += (int32_t)tile_lut[tb][cs[3]];
            }
            y_out[r + 0u] = a0;
            y_out[r + 1u] = a1;
            y_out[r + 2u] = a2;
            y_out[r + 3u] = a3;
        }

        for (; r < rows; ++r) {
            const uint8_t *p = packed_2bit_rm + r * rbytes + blk0;
            int32_t a = y_out[r];
            for (size_t tb = 0; tb < full_limit; ++tb) {
                const uint8_t c = p[tb];
                if (g_dec4_2bit_bad[c]) {
                    return -1;
                }
                a += (int32_t)tile_lut[tb][c];
            }
            if (has_partial_tail) {
                const size_t tb = tile_len - 1u;
                const uint8_t c = p[tb];
                if (g_dec4_2bit_bad[c]) {
                    return -1;
                }
                for (size_t s = tail_rem; s < 4u; ++s) {
                    if (g_dec4_2bit[c][s] != 0) {
                        return -3;
                    }
                }
                a += (int32_t)tile_lut[tb][c];
            }
            y_out[r] = a;
        }
    }
    return 0;
}

/* ============================================================================
 * Kernel 3: Canonical Row-Major `Packed24` L1-Tiled 243-Entry Activation-LUT
 * (`1.60` bits/trit, 5 trits/byte, ZERO multiplications in inner loop, 16 KiB L1 tile)
 * ============================================================================ */
static int gemv_packed24_lut_tiled_i8(
    const uint8_t *packed_rowmajor,
    const int8_t *x,
    size_t rows,
    size_t cols,
    int32_t *y_out
) {
    if (cols > PACKED24_MAX_SAFE_COLS) {
        return -5;
    }
    const size_t rbytes = packed24_row_bytes(cols);
    const size_t tail_rem = cols % 5u;
    int16_t tile_lut[PACKED24_TILE_BLOCKS][256];

    for (size_t r = 0; r < rows; ++r) {
        y_out[r] = 0;
    }

    for (size_t blk0 = 0; blk0 < rbytes; blk0 += PACKED24_TILE_BLOCKS) {
        const size_t tile_len = (blk0 + PACKED24_TILE_BLOCKS <= rbytes)
            ? PACKED24_TILE_BLOCKS
            : (rbytes - blk0);

        for (size_t tb = 0; tb < tile_len; ++tb) {
            const size_t base = (blk0 + tb) * 5u;
            const int16_t x0 = (base + 0u < cols) ? (int16_t)x[base + 0u] : 0;
            const int16_t x1 = (base + 1u < cols) ? (int16_t)x[base + 1u] : 0;
            const int16_t x2 = (base + 2u < cols) ? (int16_t)x[base + 2u] : 0;
            const int16_t x3 = (base + 3u < cols) ? (int16_t)x[base + 3u] : 0;
            const int16_t x4 = (base + 4u < cols) ? (int16_t)x[base + 4u] : 0;

            for (uint32_t code = 0; code < PACKED24_VALID_CODES; ++code) {
                const int8_t *tr = g_dec5_trits[code];
                tile_lut[tb][code] = (int16_t)(
                    (int16_t)tr[0] * x0 +
                    (int16_t)tr[1] * x1 +
                    (int16_t)tr[2] * x2 +
                    (int16_t)tr[3] * x3 +
                    (int16_t)tr[4] * x4
                );
            }
            for (uint32_t code = PACKED24_VALID_CODES; code < 256u; ++code) {
                tile_lut[tb][code] = 0;
            }
        }

        const bool has_partial_tail = (blk0 + tile_len == rbytes) && (tail_rem != 0u);
        const size_t full_limit = has_partial_tail ? (tile_len - 1u) : tile_len;

        size_t r = 0;
        for (; r + 4u <= rows; r += 4u) {
            const uint8_t *p0 = packed_rowmajor + (r + 0u) * rbytes + blk0;
            const uint8_t *p1 = packed_rowmajor + (r + 1u) * rbytes + blk0;
            const uint8_t *p2 = packed_rowmajor + (r + 2u) * rbytes + blk0;
            const uint8_t *p3 = packed_rowmajor + (r + 3u) * rbytes + blk0;
            int32_t a0 = y_out[r + 0u];
            int32_t a1 = y_out[r + 1u];
            int32_t a2 = y_out[r + 2u];
            int32_t a3 = y_out[r + 3u];

            for (size_t tb = 0; tb < full_limit; ++tb) {
                const uint8_t c0 = p0[tb];
                const uint8_t c1 = p1[tb];
                const uint8_t c2 = p2[tb];
                const uint8_t c3 = p3[tb];
                if ((c0 >= PACKED24_VALID_CODES) || (c1 >= PACKED24_VALID_CODES) ||
                    (c2 >= PACKED24_VALID_CODES) || (c3 >= PACKED24_VALID_CODES)) {
                    return -1;
                }
                const int16_t *lut = tile_lut[tb];
                a0 += (int32_t)lut[c0];
                a1 += (int32_t)lut[c1];
                a2 += (int32_t)lut[c2];
                a3 += (int32_t)lut[c3];
            }
            if (has_partial_tail) {
                const size_t tb = tile_len - 1u;
                const uint8_t cs[4] = {p0[tb], p1[tb], p2[tb], p3[tb]};
                for (int k = 0; k < 4; ++k) {
                    if (cs[k] >= PACKED24_VALID_CODES) {
                        return -1;
                    }
                    for (size_t s = tail_rem; s < 5u; ++s) {
                        if (g_dec5_trits[cs[k]][s] != 0) {
                            return -3;
                        }
                    }
                }
                a0 += (int32_t)tile_lut[tb][cs[0]];
                a1 += (int32_t)tile_lut[tb][cs[1]];
                a2 += (int32_t)tile_lut[tb][cs[2]];
                a3 += (int32_t)tile_lut[tb][cs[3]];
            }
            y_out[r + 0u] = a0;
            y_out[r + 1u] = a1;
            y_out[r + 2u] = a2;
            y_out[r + 3u] = a3;
        }

        for (; r < rows; ++r) {
            const uint8_t *p = packed_rowmajor + r * rbytes + blk0;
            int32_t a = y_out[r];
            for (size_t tb = 0; tb < full_limit; ++tb) {
                const uint8_t c = p[tb];
                if (c >= PACKED24_VALID_CODES) {
                    return -1;
                }
                a += (int32_t)tile_lut[tb][c];
            }
            if (has_partial_tail) {
                const size_t tb = tile_len - 1u;
                const uint8_t c = p[tb];
                if (c >= PACKED24_VALID_CODES) {
                    return -1;
                }
                for (size_t s = tail_rem; s < 5u; ++s) {
                    if (g_dec5_trits[c][s] != 0) {
                        return -3;
                    }
                }
                a += (int32_t)tile_lut[tb][c];
            }
            y_out[r] = a;
        }
    }
    return 0;
}

/* ============================================================================
 * Kernel 4: SIMD-Interleaved `Packed24` AVX2 Radix-9 Split + `vpshufb` + `vpmaddubsw`
 * Note: `v_row_bad` is checked per row BEFORE tail-pad validation so `-1` is never masked by `-3`.
 * On any `rc != 0`, `y_out` contents are indeterminate.
 * ============================================================================ */
static int gemv_packed24_avx2_i8(
    const uint8_t *packed_simd,
    const int8_t *x,
    size_t rows,
    size_t cols,
    int32_t *y_out
) {
    if (cols > PACKED24_MAX_SAFE_COLS) {
        return -5;
    }
    const size_t full_sb = cols / PACKED24_SUPERBLOCK_TRITS;
    const size_t rem = cols % PACKED24_SUPERBLOCK_TRITS;
    const size_t tail_bytes = packed24_row_bytes(rem);
    const size_t stride = full_sb * 32u + tail_bytes;
    const size_t tail_rem5 = rem % 5u;

#if defined(__AVX2__)
    uint8_t *x_abs = (uint8_t *)malloc(cols > 0u ? cols : 1u);
    if (!x_abs) {
        return -4;
    }
    for (size_t c = 0; c < cols; ++c) {
        const int v = (int)x[c];
        x_abs[c] = (uint8_t)(v < 0 ? -v : v);
    }
    const __m256i v_242      = _mm256_set1_epi8((char)(uint8_t)242u);
    const __m256i v_zero     = _mm256_setzero_si256();
    const __m256i v_m9       = _mm256_set1_epi16((short)7282);
    const __m256i v_m81      = _mm256_set1_epi16((short)810);
    const __m256i v_mask_sh3 = _mm256_set1_epi8((char)(uint8_t)0xF8u);
    const __m256i v_one8     = _mm256_set1_epi8(1);
    const __m256i v_ones16   = _mm256_set1_epi16(1);
    const __m256i v_lut_mod3 = _mm256_setr_epi8(
        -1, 0, 1, -1, 0, 1, -1, 0, 1, 0, 0, 0, 0, 0, 0, 0,
        -1, 0, 1, -1, 0, 1, -1, 0, 1, 0, 0, 0, 0, 0, 0, 0
    );
    const __m256i v_lut_div3 = _mm256_setr_epi8(
        -1, -1, -1, 0, 0, 0, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0,
        -1, -1, -1, 0, 0, 0, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0
    );
#endif

    for (size_t r = 0; r < rows; ++r) {
        const uint8_t *prow = packed_simd + r * stride;
        int32_t acc = 0;

#if defined(__AVX2__)
        __m256i v_acc32 = _mm256_setzero_si256();
        __m256i v_row_bad = _mm256_setzero_si256();
        for (size_t sb = 0; sb < full_sb; ++sb) {
            const size_t base = sb * PACKED24_SUPERBLOCK_TRITS;
            const __m256i vb = _mm256_loadu_si256((const __m256i *)(const void *)(prow + sb * 32u));

            v_row_bad = _mm256_or_si256(v_row_bad, _mm256_subs_epu8(vb, v_242));

            const __m256i b_lo = _mm256_unpacklo_epi8(vb, v_zero);
            const __m256i b_hi = _mm256_unpackhi_epi8(vb, v_zero);
            const __m256i q2_8 = _mm256_packus_epi16(
                _mm256_mulhi_epu16(b_lo, v_m9),
                _mm256_mulhi_epu16(b_hi, v_m9)
            );
            const __m256i q4_8 = _mm256_packus_epi16(
                _mm256_mulhi_epu16(b_lo, v_m81),
                _mm256_mulhi_epu16(b_hi, v_m81)
            );

            const __m256i q2_x9 = _mm256_add_epi8(
                _mm256_and_si256(_mm256_slli_epi16(q2_8, 3), v_mask_sh3),
                q2_8
            );
            const __m256i q4_x9 = _mm256_add_epi8(
                _mm256_and_si256(_mm256_slli_epi16(q4_8, 3), v_mask_sh3),
                q4_8
            );

            const __m256i rem01 = _mm256_sub_epi8(vb, q2_x9);
            const __m256i rem23 = _mm256_sub_epi8(q2_8, q4_x9);

            const __m256i t0 = _mm256_shuffle_epi8(v_lut_mod3, rem01);
            const __m256i t1 = _mm256_shuffle_epi8(v_lut_div3, rem01);
            const __m256i t2 = _mm256_shuffle_epi8(v_lut_mod3, rem23);
            const __m256i t3 = _mm256_shuffle_epi8(v_lut_div3, rem23);
            const __m256i t4 = _mm256_sub_epi8(q4_8, v_one8);

            const __m256i ax0 = _mm256_loadu_si256((const __m256i *)(const void *)(x_abs + base + 0u));
            const __m256i ax1 = _mm256_loadu_si256((const __m256i *)(const void *)(x_abs + base + 32u));
            const __m256i ax2 = _mm256_loadu_si256((const __m256i *)(const void *)(x_abs + base + 64u));
            const __m256i ax3 = _mm256_loadu_si256((const __m256i *)(const void *)(x_abs + base + 96u));
            const __m256i ax4 = _mm256_loadu_si256((const __m256i *)(const void *)(x_abs + base + 128u));

            const __m256i x0 = _mm256_loadu_si256((const __m256i *)(const void *)(x + base + 0u));
            const __m256i x1 = _mm256_loadu_si256((const __m256i *)(const void *)(x + base + 32u));
            const __m256i x2 = _mm256_loadu_si256((const __m256i *)(const void *)(x + base + 64u));
            const __m256i x3 = _mm256_loadu_si256((const __m256i *)(const void *)(x + base + 96u));
            const __m256i x4 = _mm256_loadu_si256((const __m256i *)(const void *)(x + base + 128u));

            const __m256i p0 = _mm256_maddubs_epi16(ax0, _mm256_sign_epi8(t0, x0));
            const __m256i p1 = _mm256_maddubs_epi16(ax1, _mm256_sign_epi8(t1, x1));
            const __m256i p2 = _mm256_maddubs_epi16(ax2, _mm256_sign_epi8(t2, x2));
            const __m256i p3 = _mm256_maddubs_epi16(ax3, _mm256_sign_epi8(t3, x3));
            const __m256i p4 = _mm256_maddubs_epi16(ax4, _mm256_sign_epi8(t4, x4));

            const __m256i s01 = _mm256_add_epi16(p0, p1);
            const __m256i s23 = _mm256_add_epi16(p2, p3);
            const __m256i s04 = _mm256_add_epi16(_mm256_add_epi16(s01, s23), p4);
            v_acc32 = _mm256_add_epi32(v_acc32, _mm256_madd_epi16(s04, v_ones16));
        }
        if (!_mm256_testz_si256(v_row_bad, v_row_bad)) {
            free(x_abs);
            return -1;
        }
        const __m128i lo128 = _mm256_castsi256_si128(v_acc32);
        const __m128i hi128 = _mm256_extracti128_si256(v_acc32, 1);
        __m128i sum128 = _mm_add_epi32(lo128, hi128);
        sum128 = _mm_add_epi32(sum128, _mm_srli_si128(sum128, 8));
        sum128 = _mm_add_epi32(sum128, _mm_srli_si128(sum128, 4));
        acc += _mm_cvtsi128_si32(sum128);
#else
        for (size_t sb = 0; sb < full_sb; ++sb) {
            const size_t base = sb * PACKED24_SUPERBLOCK_TRITS;
            const uint8_t *sbp = prow + sb * 32u;
            for (size_t lane = 0; lane < 32u; ++lane) {
                const uint8_t code = sbp[lane];
                if (code >= PACKED24_VALID_CODES) {
                    return -1;
                }
                const int8_t *tr = g_dec5_trits[code];
                acc += (int32_t)tr[0] * (int32_t)x[base + lane + 0u];
                acc += (int32_t)tr[1] * (int32_t)x[base + lane + 32u];
                acc += (int32_t)tr[2] * (int32_t)x[base + lane + 64u];
                acc += (int32_t)tr[3] * (int32_t)x[base + lane + 96u];
                acc += (int32_t)tr[4] * (int32_t)x[base + lane + 128u];
            }
        }
#endif

        const size_t tail_col0 = full_sb * PACKED24_SUPERBLOCK_TRITS;
        const uint8_t *tptr = prow + full_sb * 32u;
        for (size_t blk = 0; blk < tail_bytes; ++blk) {
            const uint8_t code = tptr[blk];
            if (code >= PACKED24_VALID_CODES) {
#if defined(__AVX2__)
                free(x_abs);
#endif
                return -1;
            }
            const int8_t *tr = g_dec5_trits[code];
            const size_t base = tail_col0 + blk * 5u;
            const size_t limit = (blk + 1u == tail_bytes && tail_rem5 != 0u) ? tail_rem5 : 5u;
            if (limit < 5u) {
                for (size_t s = limit; s < 5u; ++s) {
                    if (tr[s] != 0) {
#if defined(__AVX2__)
                        free(x_abs);
#endif
                        return -3;
                    }
                }
            }
            for (size_t s = 0; s < limit; ++s) {
                acc += (int32_t)tr[s] * (int32_t)x[base + s];
            }
        }
        y_out[r] = acc;
    }

#if defined(__AVX2__)
    free(x_abs);
#endif
    return 0;
}

/* ============================================================================
 * Self-Verification: 243-Bijection, Reciprocal Multipliers, 15 Seeds, R5, & Golden Parity
 * ============================================================================ */

typedef struct {
    uint32_t bijection_codes_verified;
    uint32_t reciprocal_codes_verified;
    uint32_t sentinel_codes_rejected;
    uint32_t seeds_bit_exact_verified;
    uint32_t golden_cases_verified;
    uint32_t r5_controls_passed;
    char golden_parity_sha256[65];
} VerifyCounts;

static int verify_bijection_and_multipliers(VerifyCounts *counts) {
    uint8_t seen[256];
    memset(seen, 0, sizeof(seen));
    uint32_t bij_count = 0;
    uint32_t recip_count = 0;

    for (int t0 = -1; t0 <= 1; ++t0) {
        for (int t1 = -1; t1 <= 1; ++t1) {
            for (int t2 = -1; t2 <= 1; ++t2) {
                for (int t3 = -1; t3 <= 1; ++t3) {
                    for (int t4 = -1; t4 <= 1; ++t4) {
                        uint8_t code = 255u;
                        if (pack5_checked((int8_t)t0, (int8_t)t1, (int8_t)t2, (int8_t)t3, (int8_t)t4, &code) != 0) {
                            return fail_closed("ERR_PACK5", "valid trit tuple rejected");
                        }
                        if (code >= PACKED24_VALID_CODES || seen[code] != 0u) {
                            return fail_closed("ERR_BIJECTION_COLLISION", "duplicate or out-of-range code");
                        }
                        seen[code] = 1u;
                        ++bij_count;
                        if (g_dec5_trits[code][0] != t0 || g_dec5_trits[code][1] != t1 ||
                            g_dec5_trits[code][2] != t2 || g_dec5_trits[code][3] != t3 ||
                            g_dec5_trits[code][4] != t4) {
                            return fail_closed("ERR_UNPACK5", "roundtrip mismatch");
                        }
                    }
                }
            }
        }
    }
    if (bij_count != PACKED24_VALID_CODES) {
        return fail_closed("ERR_CODE_COUNT", "expected 243 codes");
    }

    for (uint32_t b = 0; b < PACKED24_VALID_CODES; ++b) {
        const uint32_t q1 = (b * 21846u) >> 16;
        const uint32_t q2 = (b * 7282u) >> 16;
        const uint32_t q3 = (b * 2428u) >> 16;
        const uint32_t q4 = (b * 810u) >> 16;
        if (q1 != b / 3u || q2 != b / 9u || q3 != b / 27u || q4 != b / 81u) {
            return fail_closed("ERR_RECIPROCAL_DIV", "uint16 mulhi quotient mismatch");
        }
        const int d0 = (int)(b - 3u * q1) - 1;
        const int d1 = (int)(q1 - 3u * q2) - 1;
        const int d2 = (int)(q2 - 3u * q3) - 1;
        const int d3 = (int)(q3 - 3u * q4) - 1;
        const int d4 = (int)q4 - 1;
        if (d0 != g_dec5_trits[b][0] || d1 != g_dec5_trits[b][1] ||
            d2 != g_dec5_trits[b][2] || d3 != g_dec5_trits[b][3] ||
            d4 != g_dec5_trits[b][4]) {
            return fail_closed("ERR_RECIPROCAL_DIGIT", "trit digit mismatch");
        }
        ++recip_count;
    }
    if (recip_count != PACKED24_VALID_CODES) {
        return fail_closed("ERR_RECIP_COUNT", "expected 243 reciprocal codes");
    }
    counts->bijection_codes_verified = bij_count;
    counts->reciprocal_codes_verified = recip_count;
    return 0;
}

static int verify_15_seeds_and_r5_controls(VerifyCounts *counts) {
    static const size_t shapes[5][2] = {
        {64u, 320u},
        {53u, 325u},
        {47u, 333u},
        {39u, 159u},
        {32u, 481u},
    };
    uint32_t seeds_ok = 0;
    uint32_t sentinels_ok = 0;
    uint32_t r5_ok = 0;

    for (size_t s = 0; s < 15u; ++s) {
        uint64_t rng = UINT64_C(0x243F6A8885A308D3) ^ ((uint64_t)(s + 1u) * UINT64_C(0x9E3779B97F4A7C15));
        const size_t rows = shapes[s % 5u][0];
        const size_t cols = shapes[s % 5u][1];

        int8_t *weights = (int8_t *)malloc(rows * cols * sizeof(int8_t));
        int8_t *x = (int8_t *)malloc(cols * sizeof(int8_t));
        uint8_t *p24_rm = (uint8_t *)malloc(rows * packed24_row_bytes(cols));
        uint8_t *p24_simd = (uint8_t *)malloc(rows * packed24_interleaved_row_bytes(cols));
        uint8_t *p2bit_simd = (uint8_t *)malloc(rows * twobit_interleaved_row_bytes(cols));
        uint8_t *p2bit_rm = (uint8_t *)malloc(rows * twobit_row_bytes(cols));
        int32_t *y_ref = (int32_t *)malloc(rows * sizeof(int32_t));
        int32_t *y_2bit_simd = (int32_t *)malloc(rows * sizeof(int32_t));
        int32_t *y_2bit_lut = (int32_t *)malloc(rows * sizeof(int32_t));
        int32_t *y_lut = (int32_t *)malloc(rows * sizeof(int32_t));
        int32_t *y_avx2 = (int32_t *)malloc(rows * sizeof(int32_t));

        if (!weights || !x || !p24_rm || !p24_simd || !p2bit_simd || !p2bit_rm ||
            !y_ref || !y_2bit_simd || !y_2bit_lut || !y_lut || !y_avx2) {
            free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
            free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
            return fail_closed("ERR_OOM", "allocation failed in 15-seed test");
        }

        for (size_t i = 0; i < rows * cols; ++i) {
            weights[i] = (int8_t)((int)(splitmix64_next(&rng) % 3u) - 1);
        }
        for (size_t c = 0; c < cols; ++c) {
            x[c] = (c == 0u) ? (int8_t)(-128) : (int8_t)((int)(splitmix64_next(&rng) & 0xFFu) - 128);
        }

        if (pack_matrix_packed24_rowmajor(weights, rows, cols, p24_rm) != 0 ||
            pack_matrix_packed24_simd(weights, rows, cols, p24_simd) != 0 ||
            pack_matrix_twobit_simd(weights, rows, cols, p2bit_simd) != 0 ||
            pack_matrix_twobit_rowmajor(weights, rows, cols, p2bit_rm) != 0) {
            free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
            free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
            return fail_closed("ERR_PACK_MATRIX", "matrix packing failed");
        }

        if (gemv_naive_ref_i8(weights, x, rows, cols, y_ref) != 0 ||
            gemv_twobit_baseline_i8(p2bit_simd, x, rows, cols, y_2bit_simd) != 0 ||
            gemv_twobit_lut_tiled_i8(p2bit_rm, x, rows, cols, y_2bit_lut) != 0 ||
            gemv_packed24_lut_tiled_i8(p24_rm, x, rows, cols, y_lut) != 0 ||
            gemv_packed24_avx2_i8(p24_simd, x, rows, cols, y_avx2) != 0) {
            free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
            free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
            return fail_closed("ERR_GEMV_EXEC", "clean GEMV returned error");
        }

        for (size_t r = 0; r < rows; ++r) {
            if (y_ref[r] != y_2bit_simd[r] || y_ref[r] != y_2bit_lut[r] ||
                y_ref[r] != y_lut[r] || y_ref[r] != y_avx2[r]) {
                free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
                free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
                return fail_closed("ERR_BIT_PARITY", "kernel output diverged from exact integer reference");
            }
        }
        ++seeds_ok;

        if (s == 0u) {
            /* R5-1: ALL 13 Packed24 sentinel bytes 243..255 rejected fail-closed in BOTH kernels */
            const uint8_t saved_rm = p24_rm[17];
            const uint8_t saved_simd = p24_simd[19];
            for (uint32_t bad = 243u; bad < 256u; ++bad) {
                p24_rm[17] = (uint8_t)bad;
                p24_simd[19] = (uint8_t)bad;
                if (gemv_packed24_lut_tiled_i8(p24_rm, x, rows, cols, y_lut) != -1 ||
                    gemv_packed24_avx2_i8(p24_simd, x, rows, cols, y_avx2) != -1) {
                    free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
                    free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
                    return fail_closed("ERR_R5_SENTINEL_ESCAPE", "sentinel byte 243..255 was not rejected");
                }
                ++sentinels_ok;
            }
            p24_rm[17] = saved_rm;
            p24_simd[19] = saved_simd;
            ++r5_ok;

            /* R5-2: 2-bit reserved digit `3` rejected fail-closed in BOTH 2-bit kernels */
            const uint8_t s_2b_simd = p2bit_simd[11];
            const uint8_t s_2b_rm = p2bit_rm[11];
            p2bit_simd[11] = (uint8_t)(s_2b_simd | 0x03u);
            p2bit_rm[11] = (uint8_t)(s_2b_rm | 0x0Cu);
            if (gemv_twobit_baseline_i8(p2bit_simd, x, rows, cols, y_2bit_simd) != -1 ||
                gemv_twobit_lut_tiled_i8(p2bit_rm, x, rows, cols, y_2bit_lut) != -1) {
                free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
                free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
                return fail_closed("ERR_R5_2BIT_SENTINEL_ESCAPE", "2-bit reserved code 3 escaped");
            }
            p2bit_simd[11] = s_2b_simd;
            p2bit_rm[11] = s_2b_rm;
            ++r5_ok;

            /* R5-3: Non-ternary weight (+2) rejection across all packers and naive ref */
            const int8_t saved_w = weights[3];
            weights[3] = 2;
            if (pack_matrix_packed24_rowmajor(weights, rows, cols, p24_rm) != -2 ||
                pack_matrix_packed24_simd(weights, rows, cols, p24_simd) != -2 ||
                pack_matrix_twobit_simd(weights, rows, cols, p2bit_simd) != -2 ||
                pack_matrix_twobit_rowmajor(weights, rows, cols, p2bit_rm) != -2 ||
                gemv_naive_ref_i8(weights, x, rows, cols, y_ref) != -2) {
                free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
                free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
                return fail_closed("ERR_R5_NONTERNARY_ESCAPE", "weight +2 was not rejected");
            }
            weights[3] = saved_w;
            ++r5_ok;

            /* R5-4: int32_t overflow guard `cols > 16777215` fails closed with -5 */
            if (gemv_naive_ref_i8(weights, x, rows, PACKED24_MAX_SAFE_COLS + 1u, y_ref) != -5 ||
                gemv_twobit_baseline_i8(p2bit_simd, x, rows, PACKED24_MAX_SAFE_COLS + 1u, y_2bit_simd) != -5 ||
                gemv_twobit_lut_tiled_i8(p2bit_rm, x, rows, PACKED24_MAX_SAFE_COLS + 1u, y_2bit_lut) != -5 ||
                gemv_packed24_lut_tiled_i8(p24_rm, x, rows, PACKED24_MAX_SAFE_COLS + 1u, y_lut) != -5 ||
                gemv_packed24_avx2_i8(p24_simd, x, rows, PACKED24_MAX_SAFE_COLS + 1u, y_avx2) != -5) {
                free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
                free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
                return fail_closed("ERR_R5_COL_BOUND_ESCAPE", "cols > 16777215 was not rejected");
            }
            ++r5_ok;
        }

        if (s == 2u) {
            /* R5-5: Nonzero tail-pad trit rejected (-3) on Packed24 AND 2-bit kernels (cols=333) */
            uint8_t bad_tail = 0;
            (void)pack5_checked(1, 0, -1, 0, 1, &bad_tail); /* slot 4 = +1 != 0 */
            const size_t rm_last = packed24_row_bytes(cols) - 1u;
            const size_t simd_last = packed24_interleaved_row_bytes(cols) - 1u;
            const uint8_t s_rm = p24_rm[rm_last];
            const uint8_t s_simd = p24_simd[simd_last];
            p24_rm[rm_last] = bad_tail;
            p24_simd[simd_last] = bad_tail;
            if (gemv_packed24_lut_tiled_i8(p24_rm, x, rows, cols, y_lut) != -3 ||
                gemv_packed24_avx2_i8(p24_simd, x, rows, cols, y_avx2) != -3) {
                free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
                free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
                return fail_closed("ERR_R5_TAILPAD_ESCAPE", "nonzero Packed24 tail-pad trit escaped");
            }
            /* Also test precedence: sentinel in full block (-1) must beat tail pad (-3) on same row. */
            const uint8_t s_sb0 = p24_simd[0];
            p24_simd[0] = 250u;
            if (gemv_packed24_avx2_i8(p24_simd, x, rows, cols, y_avx2) != -1) {
                free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
                free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
                return fail_closed("ERR_R5_SENTINEL_MASKED", "tail-pad masked full-block sentinel");
            }
            p24_simd[0] = s_sb0;
            p24_rm[rm_last] = s_rm;
            p24_simd[simd_last] = s_simd;
            ++r5_ok;

            /* R5-6: 2-bit nonzero tail-pad trit rejected (-3) on BOTH 2-bit kernels (333 % 4 == 1) */
            const size_t tb_simd_last = twobit_interleaved_row_bytes(cols) - 1u;
            const size_t tb_rm_last = twobit_row_bytes(cols) - 1u;
            const uint8_t s_tb_simd = p2bit_simd[tb_simd_last];
            const uint8_t s_tb_rm = p2bit_rm[tb_rm_last];
            /* Slot 0 valid (0..2), set slot 3 = digit 2 (+1 != 0) */
            const uint8_t bad_2b_tail = (uint8_t)((s_tb_rm & 0x3Fu) | (2u << 6));
            p2bit_simd[tb_simd_last] = bad_2b_tail;
            p2bit_rm[tb_rm_last] = bad_2b_tail;
            if (gemv_twobit_baseline_i8(p2bit_simd, x, rows, cols, y_2bit_simd) != -3 ||
                gemv_twobit_lut_tiled_i8(p2bit_rm, x, rows, cols, y_2bit_lut) != -3) {
                free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
                free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
                return fail_closed("ERR_R5_2BIT_TAILPAD_ESCAPE", "nonzero 2-bit tail-pad trit escaped");
            }
            p2bit_simd[tb_simd_last] = s_tb_simd;
            p2bit_rm[tb_rm_last] = s_tb_rm;
            ++r5_ok;
        }

        free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
        free(y_ref); free(y_2bit_simd); free(y_2bit_lut); free(y_lut); free(y_avx2);
    }

    if (seeds_ok != 15u || sentinels_ok != 13u || r5_ok != 6u) {
        return fail_closed("ERR_COUNTER_MISMATCH", "verification counters incomplete");
    }
    counts->seeds_bit_exact_verified = seeds_ok;
    counts->sentinel_codes_rejected = sentinels_ok;
    counts->r5_controls_passed = r5_ok;
    return 0;
}

/* ============================================================================
 * Cross-Language C11 <-> Python Golden Parity
 * ============================================================================ */

static int run_golden_parity(bool dump_json, VerifyCounts *counts) {
    static const size_t golden_shapes[7][2] = {
        {16u, 640u},
        {13u, 163u},
        {11u, 129u},
        {9u, 7u},
        {1u, 1u},
        {0u, 5u},
        {5u, 0u},
    };
    Sha256Ctx sha;
    sha256_init(&sha);
    sha256_update_str(&sha, "{\"cases\":[");

    if (dump_json) {
        printf("{\n  \"cases\": [\n");
    }

    uint32_t cases_ok = 0;
    for (size_t idx = 0; idx < 7u; ++idx) {
        const size_t rows = golden_shapes[idx][0];
        const size_t cols = golden_shapes[idx][1];
        const size_t rbytes = packed24_row_bytes(cols);
        const size_t p24_rm_sz = rows * rbytes;
        const size_t p24_simd_sz = rows * packed24_interleaved_row_bytes(cols);
        const size_t p2bit_simd_sz = rows * twobit_interleaved_row_bytes(cols);
        const size_t p2bit_rm_sz = rows * twobit_row_bytes(cols);

        uint64_t rng = UINT64_C(0x5041434B45443234) ^
            ((uint64_t)(idx + 1u) * UINT64_C(0x9E3779B97F4A7C15));

        int8_t *weights = (int8_t *)malloc((rows * cols > 0u) ? rows * cols : 1u);
        int8_t *x = (int8_t *)malloc((cols > 0u) ? cols : 1u);
        uint8_t *p24_rm = (uint8_t *)malloc((p24_rm_sz > 0u) ? p24_rm_sz : 1u);
        uint8_t *p24_simd = (uint8_t *)malloc((p24_simd_sz > 0u) ? p24_simd_sz : 1u);
        uint8_t *p2bit_simd = (uint8_t *)malloc((p2bit_simd_sz > 0u) ? p2bit_simd_sz : 1u);
        uint8_t *p2bit_rm = (uint8_t *)malloc((p2bit_rm_sz > 0u) ? p2bit_rm_sz : 1u);
        int32_t *y_ref = (int32_t *)malloc((rows > 0u) ? rows * sizeof(int32_t) : sizeof(int32_t));
        int32_t *y_2bs = (int32_t *)malloc((rows > 0u) ? rows * sizeof(int32_t) : sizeof(int32_t));
        int32_t *y_2bl = (int32_t *)malloc((rows > 0u) ? rows * sizeof(int32_t) : sizeof(int32_t));
        int32_t *y_lut = (int32_t *)malloc((rows > 0u) ? rows * sizeof(int32_t) : sizeof(int32_t));
        int32_t *y_avx = (int32_t *)malloc((rows > 0u) ? rows * sizeof(int32_t) : sizeof(int32_t));

        if (!weights || !x || !p24_rm || !p24_simd || !p2bit_simd || !p2bit_rm ||
            !y_ref || !y_2bs || !y_2bl || !y_lut || !y_avx) {
            free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
            free(y_ref); free(y_2bs); free(y_2bl); free(y_lut); free(y_avx);
            return fail_closed("ERR_GOLDEN_OOM", "allocation failed in golden parity");
        }

        for (size_t i = 0; i < rows * cols; ++i) {
            weights[i] = (int8_t)((int)(splitmix64_next(&rng) % 3u) - 1);
        }
        for (size_t c = 0; c < cols; ++c) {
            const uint64_t raw = splitmix64_next(&rng) & 0xFFu;
            if (c == 0u) {
                x[c] = (int8_t)(-128);
            } else if (c == 1u) {
                x[c] = (int8_t)(127);
            } else {
                x[c] = (int8_t)((int)raw - 128);
            }
        }

        if (pack_matrix_packed24_rowmajor(weights, rows, cols, p24_rm) != 0 ||
            pack_matrix_packed24_simd(weights, rows, cols, p24_simd) != 0 ||
            pack_matrix_twobit_simd(weights, rows, cols, p2bit_simd) != 0 ||
            pack_matrix_twobit_rowmajor(weights, rows, cols, p2bit_rm) != 0 ||
            gemv_naive_ref_i8(weights, x, rows, cols, y_ref) != 0 ||
            gemv_twobit_baseline_i8(p2bit_simd, x, rows, cols, y_2bs) != 0 ||
            gemv_twobit_lut_tiled_i8(p2bit_rm, x, rows, cols, y_2bl) != 0 ||
            gemv_packed24_lut_tiled_i8(p24_rm, x, rows, cols, y_lut) != 0 ||
            gemv_packed24_avx2_i8(p24_simd, x, rows, cols, y_avx) != 0) {
            free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
            free(y_ref); free(y_2bs); free(y_2bl); free(y_lut); free(y_avx);
            return fail_closed("ERR_GOLDEN_EXEC", "golden case failed execution");
        }

        for (size_t r = 0; r < rows; ++r) {
            if (y_ref[r] != y_2bs[r] || y_ref[r] != y_2bl[r] ||
                y_ref[r] != y_lut[r] || y_ref[r] != y_avx[r]) {
                free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
                free(y_ref); free(y_2bs); free(y_2bl); free(y_lut); free(y_avx);
                return fail_closed("ERR_GOLDEN_PARITY", "golden kernel mismatch");
            }
        }

        /* Feed exact canonical JSON representation (sorted keys, compact separators) into SHA-256 */
        char hdr[128];
        if (idx > 0u) {
            sha256_update_str(&sha, ",");
        }
        snprintf(hdr, sizeof(hdr), "{\"case_idx\":%zu,\"cols\":%zu,\"packed24_hex\":\"", idx, cols);
        sha256_update_str(&sha, hdr);

        static const char hex_chars[17] = "0123456789abcdef";
        char hex2[2];
        for (size_t b = 0; b < p24_rm_sz; ++b) {
            hex2[0] = hex_chars[(p24_rm[b] >> 4) & 0xFu];
            hex2[1] = hex_chars[p24_rm[b] & 0xFu];
            sha256_update(&sha, hex2, 2u);
        }

        char mid[128];
        snprintf(mid, sizeof(mid), "\",\"packed24_row_bytes\":%zu,\"rows\":%zu,\"y_i32\":[", rbytes, rows);
        sha256_update_str(&sha, mid);
        for (size_t r = 0; r < rows; ++r) {
            char num[32];
            snprintf(num, sizeof(num), "%s%" PRId32, (r > 0u) ? "," : "", y_ref[r]);
            sha256_update_str(&sha, num);
        }
        sha256_update_str(&sha, "]}");

        if (dump_json) {
            printf("    {\n");
            printf("      \"case_idx\": %zu,\n", idx);
            printf("      \"cols\": %zu,\n", cols);
            printf("      \"packed24_hex\": \"");
            for (size_t b = 0; b < p24_rm_sz; ++b) {
                printf("%02x", (unsigned)p24_rm[b]);
            }
            printf("\",\n");
            printf("      \"packed24_row_bytes\": %zu,\n", rbytes);
            printf("      \"rows\": %zu,\n", rows);
            printf("      \"y_i32\": [");
            for (size_t r = 0; r < rows; ++r) {
                printf("%s%" PRId32, (r > 0u) ? ", " : "", y_ref[r]);
            }
            printf("]\n");
            printf("    }%s\n", (idx + 1u < 7u) ? "," : "");
        }

        ++cases_ok;
        free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
        free(y_ref); free(y_2bs); free(y_2bl); free(y_lut); free(y_avx);
    }

    /* Verify all 13 sentinel bytes 243..255 return -1 on golden 1x5 stream */
    const int8_t x_s[5] = {-128, 127, 0, -1, 1};
    int32_t y_s[1] = {0};
    int sent_rc[13];
    sha256_update_str(&sha, "],\"schema\":\"soko_packed24_transfer.golden_parity.v1\",\"sentinel_rc_243_255\":[");
    for (uint32_t bad = 243u; bad < 256u; ++bad) {
        const uint8_t bbuf[1] = {(uint8_t)bad};
        const int rc_lut = gemv_packed24_lut_tiled_i8(bbuf, x_s, 1u, 5u, y_s);
        const int rc_avx = gemv_packed24_avx2_i8(bbuf, x_s, 1u, 5u, y_s);
        if (rc_lut != -1 || rc_avx != -1) {
            return fail_closed("ERR_GOLDEN_SENTINEL", "golden sentinel 243..255 escaped");
        }
        sent_rc[bad - 243u] = -1;
        sha256_update_str(&sha, (bad > 243u) ? ",-1" : "-1");
    }
    sha256_update_str(&sha, "]}");

    char hex_out[65];
    sha256_final_hex(&sha, hex_out);

    if (dump_json) {
        printf("  ],\n");
        printf("  \"golden_parity_sha256\": \"%s\",\n", hex_out);
        printf("  \"schema\": \"soko_packed24_transfer.golden_parity.v1\",\n");
        printf("  \"sentinel_rc_243_255\": [");
        for (int i = 0; i < 13; ++i) {
            printf("%s%d", (i > 0) ? ", " : "", sent_rc[i]);
        }
        printf("]\n}\n");
    }

    if (counts) {
        counts->golden_cases_verified = cases_ok;
        memcpy(counts->golden_parity_sha256, hex_out, 65u);
    }
    return 0;
}

/* ============================================================================
 * Fair Mutually-Aligned Benchmark (4096, 5120, 6400, 11008; L3 + DRAM)
 * ============================================================================ */

typedef struct {
    const char *regime;
    size_t rows;
    size_t cols;
    bool aligned_640;
    size_t p24_bytes;
    size_t twobit_bytes;
    uint64_t ns_naive;
    uint64_t ns_twobit_simd;
    uint64_t ns_twobit_lut;
    uint64_t ns_p24_lut;
    uint64_t ns_p24_avx2;
} BenchResult;

static int run_benchmark(const char *regime, size_t rows, size_t cols, size_t iters, BenchResult *res_out) {
    if (rows == 0u || cols == 0u || iters == 0u) {
        return fail_closed("ERR_BENCH_ARGS", "rows, cols, and iters must be > 0");
    }
    int8_t *weights = (int8_t *)malloc(rows * cols * sizeof(int8_t));
    int8_t *x = (int8_t *)malloc(cols * sizeof(int8_t));
    const size_t p24_rm_bytes = rows * packed24_row_bytes(cols);
    const size_t p24_simd_bytes = rows * packed24_interleaved_row_bytes(cols);
    const size_t p2bit_simd_bytes = rows * twobit_interleaved_row_bytes(cols);
    const size_t p2bit_rm_bytes = rows * twobit_row_bytes(cols);

    uint8_t *p24_rm = (uint8_t *)malloc(p24_rm_bytes);
    uint8_t *p24_simd = (uint8_t *)malloc(p24_simd_bytes);
    uint8_t *p2bit_simd = (uint8_t *)malloc(p2bit_simd_bytes);
    uint8_t *p2bit_rm = (uint8_t *)malloc(p2bit_rm_bytes);
    int32_t *y_ref = (int32_t *)malloc(rows * sizeof(int32_t));
    int32_t *y_2bs = (int32_t *)malloc(rows * sizeof(int32_t));
    int32_t *y_2bl = (int32_t *)malloc(rows * sizeof(int32_t));
    int32_t *y_lut = (int32_t *)malloc(rows * sizeof(int32_t));
    int32_t *y_avx2 = (int32_t *)malloc(rows * sizeof(int32_t));

    if (!weights || !x || !p24_rm || !p24_simd || !p2bit_simd || !p2bit_rm ||
        !y_ref || !y_2bs || !y_2bl || !y_lut || !y_avx2) {
        free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
        free(y_ref); free(y_2bs); free(y_2bl); free(y_lut); free(y_avx2);
        return fail_closed("ERR_BENCH_OOM", "allocation failed in benchmark");
    }

    uint64_t rng = UINT64_C(0xA4093822299F31D0) ^ ((uint64_t)cols * UINT64_C(0x9E3779B97F4A7C15));
    for (size_t i = 0; i < rows * cols; ++i) {
        weights[i] = (int8_t)((int)(splitmix64_next(&rng) % 3u) - 1);
    }
    for (size_t c = 0; c < cols; ++c) {
        x[c] = (c == 0u) ? (int8_t)(-128) : (int8_t)((int)(splitmix64_next(&rng) & 0xFFu) - 128);
    }

    if (pack_matrix_packed24_rowmajor(weights, rows, cols, p24_rm) != 0 ||
        pack_matrix_packed24_simd(weights, rows, cols, p24_simd) != 0 ||
        pack_matrix_twobit_simd(weights, rows, cols, p2bit_simd) != 0 ||
        pack_matrix_twobit_rowmajor(weights, rows, cols, p2bit_rm) != 0) {
        free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
        free(y_ref); free(y_2bs); free(y_2bl); free(y_lut); free(y_avx2);
        return fail_closed("ERR_BENCH_PACK", "pack failed");
    }

    /* Programmatic footprint & exact 4:5 compression-ratio gate */
    if (p24_simd_bytes >= p2bit_simd_bytes || p24_rm_bytes >= p2bit_rm_bytes) {
        free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
        free(y_ref); free(y_2bs); free(y_2bl); free(y_lut); free(y_avx2);
        return fail_closed("ERR_COMPRESSION_GATE", "Packed24 bytes not strictly less than 2-bit");
    }
    const bool is_640_aligned = (cols % 640u == 0u);
    if (is_640_aligned) {
        if (5u * p24_simd_bytes != 4u * p2bit_simd_bytes ||
            5u * p24_rm_bytes != 4u * p2bit_rm_bytes) {
            free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
            free(y_ref); free(y_2bs); free(y_2bl); free(y_lut); free(y_avx2);
            return fail_closed("ERR_EXACT_4_5_RATIO_GATE", "640-aligned width violated exact 4:5 byte law");
        }
    }

    /* Warmup + bit-exact parity verification across ALL 5 kernels */
    if (gemv_naive_ref_i8(weights, x, rows, cols, y_ref) != 0 ||
        gemv_twobit_baseline_i8(p2bit_simd, x, rows, cols, y_2bs) != 0 ||
        gemv_twobit_lut_tiled_i8(p2bit_rm, x, rows, cols, y_2bl) != 0 ||
        gemv_packed24_lut_tiled_i8(p24_rm, x, rows, cols, y_lut) != 0 ||
        gemv_packed24_avx2_i8(p24_simd, x, rows, cols, y_avx2) != 0) {
        free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
        free(y_ref); free(y_2bs); free(y_2bl); free(y_lut); free(y_avx2);
        return fail_closed("ERR_BENCH_WARMUP", "warmup GEMV failed");
    }
    for (size_t r = 0; r < rows; ++r) {
        if (y_ref[r] != y_2bs[r] || y_ref[r] != y_2bl[r] ||
            y_ref[r] != y_lut[r] || y_ref[r] != y_avx2[r]) {
            free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
            free(y_ref); free(y_2bs); free(y_2bl); free(y_lut); free(y_avx2);
            return fail_closed("ERR_BENCH_PARITY", "benchmark output mismatch");
        }
    }

    volatile int32_t sink = 0;
    uint64_t t0 = 0, t1 = 0;
    int rc_bench = 0;
    uint64_t ns_naive = 0, ns_2b_simd = 0, ns_2b_lut = 0, ns_lut = 0, ns_avx2 = 0;

    if (monotonic_ns_checked(&t0) != 0) { rc_bench = fail_closed("ERR_CLOCK", "clock_gettime failed"); goto cleanup; }
    for (size_t it = 0; it < iters; ++it) {
        (void)gemv_naive_ref_i8(weights, x, rows, cols, y_ref);
        sink ^= y_ref[it % rows];
    }
    if (monotonic_ns_checked(&t1) != 0 || t1 < t0) { rc_bench = fail_closed("ERR_CLOCK", "clock_gettime failed"); goto cleanup; }
    ns_naive = (t1 - t0) / iters;

    if (monotonic_ns_checked(&t0) != 0) { rc_bench = fail_closed("ERR_CLOCK", "clock_gettime failed"); goto cleanup; }
    for (size_t it = 0; it < iters; ++it) {
        (void)gemv_twobit_baseline_i8(p2bit_simd, x, rows, cols, y_2bs);
        sink ^= y_2bs[it % rows];
    }
    if (monotonic_ns_checked(&t1) != 0 || t1 < t0) { rc_bench = fail_closed("ERR_CLOCK", "clock_gettime failed"); goto cleanup; }
    ns_2b_simd = (t1 - t0) / iters;

    if (monotonic_ns_checked(&t0) != 0) { rc_bench = fail_closed("ERR_CLOCK", "clock_gettime failed"); goto cleanup; }
    for (size_t it = 0; it < iters; ++it) {
        (void)gemv_twobit_lut_tiled_i8(p2bit_rm, x, rows, cols, y_2bl);
        sink ^= y_2bl[it % rows];
    }
    if (monotonic_ns_checked(&t1) != 0 || t1 < t0) { rc_bench = fail_closed("ERR_CLOCK", "clock_gettime failed"); goto cleanup; }
    ns_2b_lut = (t1 - t0) / iters;

    if (monotonic_ns_checked(&t0) != 0) { rc_bench = fail_closed("ERR_CLOCK", "clock_gettime failed"); goto cleanup; }
    for (size_t it = 0; it < iters; ++it) {
        (void)gemv_packed24_lut_tiled_i8(p24_rm, x, rows, cols, y_lut);
        sink ^= y_lut[it % rows];
    }
    if (monotonic_ns_checked(&t1) != 0 || t1 < t0) { rc_bench = fail_closed("ERR_CLOCK", "clock_gettime failed"); goto cleanup; }
    ns_lut = (t1 - t0) / iters;

    if (monotonic_ns_checked(&t0) != 0) { rc_bench = fail_closed("ERR_CLOCK", "clock_gettime failed"); goto cleanup; }
    for (size_t it = 0; it < iters; ++it) {
        (void)gemv_packed24_avx2_i8(p24_simd, x, rows, cols, y_avx2);
        sink ^= y_avx2[it % rows];
    }
    if (monotonic_ns_checked(&t1) != 0 || t1 < t0) { rc_bench = fail_closed("ERR_CLOCK", "clock_gettime failed"); goto cleanup; }
    ns_avx2 = (t1 - t0) / iters;
    (void)sink;

    res_out->regime = regime;
    res_out->rows = rows;
    res_out->cols = cols;
    res_out->aligned_640 = is_640_aligned;
    res_out->p24_bytes = p24_simd_bytes;
    res_out->twobit_bytes = p2bit_simd_bytes;
    res_out->ns_naive = ns_naive;
    res_out->ns_twobit_simd = ns_2b_simd;
    res_out->ns_twobit_lut = ns_2b_lut;
    res_out->ns_p24_lut = ns_lut;
    res_out->ns_p24_avx2 = ns_avx2;

cleanup:
    free(weights); free(x); free(p24_rm); free(p24_simd); free(p2bit_simd); free(p2bit_rm);
    free(y_ref); free(y_2bs); free(y_2bl); free(y_lut); free(y_avx2);
    return rc_bench;
}

int main(int argc, char **argv) {
    bool quick_san = false;
    bool dump_golden = false;
    for (int i = 1; i < argc; ++i) {
        if (strcmp(argv[i], "--quick") == 0) {
            quick_san = true;
        } else if (strcmp(argv[i], "--dump-golden") == 0) {
            dump_golden = true;
        } else {
            return fail_closed("ERR_CLI_ARG", argv[i]);
        }
    }

    init_packed24_tables();
    if (dump_golden) {
        return run_golden_parity(true, NULL);
    }

    VerifyCounts counts;
    memset(&counts, 0, sizeof(counts));
    if (verify_bijection_and_multipliers(&counts) != 0) {
        return 2;
    }
    if (verify_15_seeds_and_r5_controls(&counts) != 0) {
        return 2;
    }
    if (run_golden_parity(false, &counts) != 0) {
        return 2;
    }

    /* Fair mutually-aligned (`lcm(160,128)=640`: 5120, 6400) & real LLM (`4096, 11008`) widths */
    typedef struct {
        const char *regime;
        size_t rows_full;
        size_t rows_quick;
        size_t cols;
        size_t iters_full;
        size_t iters_quick;
    } BenchSpec;

    static const BenchSpec specs[8] = {
        /* L3-resident (`< 24 MiB` L3) */
        {"L3_resident",    4096u,  256u,  4096u, 20u, 1u},
        {"L3_resident",    4096u,  256u,  5120u, 20u, 1u},
        {"L3_resident",    4096u,  256u,  6400u, 20u, 1u},
        {"L3_resident",    4096u,  256u, 11008u, 12u, 1u},
        /* DRAM-streaming (`> 24 MiB` L3: 25.62..40.00 MiB Packed24 vs 32.00..50.00 MiB 2-bit) */
        {"DRAM_streaming", 32768u, 512u,  4096u, 10u, 1u},
        {"DRAM_streaming", 32768u, 512u,  5120u, 10u, 1u},
        {"DRAM_streaming", 32768u, 512u,  6400u, 10u, 1u},
        {"DRAM_streaming", 16384u, 256u, 11008u, 10u, 1u},
    };

    BenchResult results[8];
    for (size_t i = 0; i < 8u; ++i) {
        const size_t r = quick_san ? specs[i].rows_quick : specs[i].rows_full;
        const size_t it = quick_san ? specs[i].iters_quick : specs[i].iters_full;
        if (run_benchmark(specs[i].regime, r, specs[i].cols, it, &results[i]) != 0) {
            return 2;
        }
    }

    const int avx2_enabled =
#if defined(__AVX2__)
        1;
#else
        0;
#endif

    printf("{\n");
    printf("  \"schema\": \"soko_packed24_transfer.c11_lut_probe.v2\",\n");
    printf("  \"status\": \"PASS\",\n");
    printf("  \"avx2_compiled\": %d,\n", avx2_enabled);
    printf("  \"quick_mode\": %s,\n", quick_san ? "true" : "false");
    printf("  \"bijection_codes_verified\": %" PRIu32 ",\n", counts.bijection_codes_verified);
    printf("  \"reciprocal_codes_verified\": %" PRIu32 ",\n", counts.reciprocal_codes_verified);
    printf("  \"sentinel_codes_rejected\": %" PRIu32 ",\n", counts.sentinel_codes_rejected);
    printf("  \"seeds_bit_exact_verified\": %" PRIu32 ",\n", counts.seeds_bit_exact_verified);
    printf("  \"golden_cases_verified\": %" PRIu32 ",\n", counts.golden_cases_verified);
    printf("  \"r5_controls_passed\": %" PRIu32 ",\n", counts.r5_controls_passed);
    printf("  \"golden_parity_sha256\": \"%s\",\n", counts.golden_parity_sha256);
    printf("  \"benchmarks\": [\n");
    for (size_t i = 0; i < 8u; ++i) {
        const BenchResult *b = &results[i];
        const double p24_mib = (double)b->p24_bytes / 1048576.0;
        const double tb_mib = (double)b->twobit_bytes / 1048576.0;
        const double byte_red_pct = 100.0 * (1.0 - ((double)b->p24_bytes / (double)b->twobit_bytes));
        const double avx2_ratio = (b->ns_p24_avx2 > 0u) ? ((double)b->ns_twobit_simd / (double)b->ns_p24_avx2) : 0.0;
        const double lut_ratio = (b->ns_p24_lut > 0u) ? ((double)b->ns_twobit_lut / (double)b->ns_p24_lut) : 0.0;
        printf("    {\n");
        printf("      \"regime\": \"%s\", \"rows\": %zu, \"cols\": %zu, \"aligned_640\": %s,\n",
               b->regime, b->rows, b->cols, b->aligned_640 ? "true" : "false");
        printf("      \"packed24_bytes\": %zu, \"twobit_bytes\": %zu,\n", b->p24_bytes, b->twobit_bytes);
        printf("      \"packed24_mib\": %.3f, \"twobit_mib\": %.3f, \"byte_reduction_pct\": %.3f,\n",
               p24_mib, tb_mib, byte_red_pct);
        printf("      \"naive_ns\": %" PRIu64 ", \"twobit_simd_ns\": %" PRIu64 ", \"twobit_lut_ns\": %" PRIu64 ",\n",
               b->ns_naive, b->ns_twobit_simd, b->ns_twobit_lut);
        printf("      \"packed24_lut_ns\": %" PRIu64 ", \"packed24_avx2_ns\": %" PRIu64 ",\n",
               b->ns_p24_lut, b->ns_p24_avx2);
        printf("      \"avx2_vs_twobit_ratio\": %.4f, \"p24_lut_vs_twobit_lut_ratio\": %.4f\n",
               avx2_ratio, lut_ratio);
        printf("    }%s\n", (i + 1u < 8u) ? "," : "");
    }
    printf("  ]\n");
    printf("}\n");
    return 0;
}
