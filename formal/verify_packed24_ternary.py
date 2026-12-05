#!/usr/bin/env python3
"""Exact-Q & Integer Verifier for Packed24 Base-3 Ternary LUT GEMV & Flow-Cut Soundness.

Pure Python 3 stdlib (`fractions.Fraction` + exact `int` only):
- Zero floating-point literals, zero `float()`/`complex()` calls, zero `ast.Div` (`/`),
  zero `ast.Pow` (`**`), zero `pow()` calls, zero float format specs, zero bare `assert`s.
- Deterministic SplitMix64 integer PRNG across 15 fixed seeds (`0` unseeded RNG calls).
- Verifies:
  1. Exhaustive `3^5 = 243` base-3 `pack5`/`unpack5` bijection (`{-1, 0, +1}^5 <-> 0..242`),
     exact `13/256` fail-closed `UInt8` sentinel rejection (`243..255`), exact `-20%` (`4/5`)
     bit/byte reduction vs 2-bit/trit packing, and arbitrary-`N` `<= 4` padding bounds across
     `N = 0..1024` plus production ternary LLM dimensions (`4096x4096`, `4096x11008`, `4096x14336`).
  2. Bit-for-bit exact-Q dot-product & GEMV equivalence across 15 seeded ternary layers (aligned
     and tail-padded shapes, exact rational row/group scales `alpha_r in Q_{>0}` and input vectors
     `x in Q^K`) comparing:
       (a) Naive `{-1, 0, +1}` exact-Q GEMV,
       (b) `Packed24` 243-entry weight-decode LUT GEMV (`DEC5_LUT[243]`),
       (c) `Packed24` 243-entry activation-precomputed LUT GEMV (`ACT_LUT[blocks][243]`).
  3. Exact integer flow-cut weak/strong duality, Picard-Queyranne `sink_minimal` vs `source_minimal`
     cut inclusion across all minimum `s-t` cuts on 15 seeded directed graphs, monotone potential
     unreachability, and the 4-placement Lawler shared-predicate hyperedge cross-pair obstruction.
  4. Nine domain-valid negative controls (`R5_01..R5_09`) hitting distinct machine-readable
     error codes (`243..255` sentinel bytes, corrupted LUT entry, wrong rational scale, non-ternary
     weight `{+2, -2}`, nonzero tail-pad trit, nonpositive scale, out-of-range byte, spoofed cut,
     and illegal conservation breach / teleport).
"""

from __future__ import annotations

import ast
import hashlib
import json
import sys
from collections import deque
from fractions import Fraction
from pathlib import Path
from typing import Any, Sequence

TRIT_TO_DIGIT: dict[int, int] = {-1: 0, 0: 1, 1: 2}
DIGIT_TO_TRIT: tuple[int, int, int] = (-1, 0, 1)
POW3_5: tuple[int, int, int, int, int] = (1, 3, 9, 27, 81)
VALID_PACKED24_CODES: int = 243
UINT8_CARDINALITY: int = 256
SENTINEL_COUNT: int = 13
MASK64: int = (1 << 64) - 1

SEEDS_15: tuple[int, ...] = (
    0x243F6A8885A308D3,
    0x13198A2E03707344,
    0xA4093822299F31D0,
    0x082EFA98EC4E6C89,
    0x452821E638D01377,
    0xBE5466CF34E90C6C,
    0xC0AC29B7C97C50DD,
    0x3F84D5B5B5470917,
    0x9216D5D98979FB1B,
    0xD1310BA698DFB5AC,
    0x2FFD72DBD01ADFB7,
    0xB8E1AFED6A267E96,
    0xBA7C9045F12C7F99,
    0x24A19947B3916CF7,
    0x0801F2E2858EFC16,
)


class Packed24VerificationError(Exception):
    """Fail-closed verification exception carrying a machine-readable code."""

    def __init__(self, code: str, detail: str) -> None:
        super().__init__(f"{code}: {detail}")
        self.code = code
        self.detail = detail


def require_ok(cond: bool, code: str, detail: str) -> None:
    if type(cond) is not bool or not cond:
        raise Packed24VerificationError(code, detail)


def require_strict_int(val: Any, name: str) -> int:
    if type(val) is not int:
        raise Packed24VerificationError(
            "ERR_STRICT_INT_REQUIRED",
            f"{name} must be exact int, got {type(val).__name__}",
        )
    return val


def require_strict_frac(val: Any, name: str) -> Fraction:
    if type(val) is not Fraction:
        raise Packed24VerificationError(
            "ERR_STRICT_FRAC_REQUIRED",
            f"{name} must be exact Fraction, got {type(val).__name__}",
        )
    return val


def frac_div(num: Fraction, den: Fraction) -> Fraction:
    require_strict_frac(num, "num")
    require_strict_frac(den, "den")
    require_ok(den.numerator != 0, "ERR_ZERO_DENOMINATOR", "division by zero Fraction")
    return Fraction(num.numerator * den.denominator, num.denominator * den.numerator)


def fmt_q(val: Fraction) -> str:
    require_strict_frac(val, "val")
    return f"{val.numerator}/{val.denominator}"


class SplitMix64:
    """Deterministic 64-bit integer PRNG with zero floating-point operations."""

    def __init__(self, seed: int) -> None:
        require_strict_int(seed, "seed")
        self.state: int = seed & MASK64

    def next_u64(self) -> int:
        self.state = (self.state + 0x9E3779B97F4A7C15) & MASK64
        z = self.state
        z = ((z ^ (z >> 30)) * 0xBF58476D1CE4E5B9) & MASK64
        z = ((z ^ (z >> 27)) * 0x94D049BB133111EB) & MASK64
        return (z ^ (z >> 31)) & MASK64

    def next_mod(self, modulus: int) -> int:
        require_strict_int(modulus, "modulus")
        require_ok(modulus > 0, "ERR_BAD_MODULUS", "modulus must be > 0")
        return self.next_u64() % modulus


# ============================================================================
# 1. Exact Packed24 5-Trit/Byte Codec & 243-Entry LUTs
# ============================================================================


def pack5_trits(t0: int, t1: int, t2: int, t3: int, t4: int) -> int:
    """Encode 5 signed trits in {-1, 0, +1} into a single UInt8 code in 0..242."""
    trits = (t0, t1, t2, t3, t4)
    acc = 0
    for idx, t in enumerate(trits):
        require_strict_int(t, f"t{idx}")
        if t not in TRIT_TO_DIGIT:
            raise Packed24VerificationError(
                "ERR_NON_TERNARY_WEIGHT",
                f"trit slot {idx} has non-ternary value {t}; expected {{-1, 0, +1}}",
            )
        acc += TRIT_TO_DIGIT[t] * POW3_5[idx]
    require_ok(0 <= acc < VALID_PACKED24_CODES, "ERR_PACK_OVERFLOW", f"code {acc} >= 243")
    return acc


def unpack5_byte(byte_val: int) -> tuple[int, int, int, int, int]:
    """Fail-closed UInt8 decoder: accepts 0..242, rejects sentinel codes 243..255."""
    require_strict_int(byte_val, "byte_val")
    if byte_val < 0 or byte_val >= UINT8_CARDINALITY:
        raise Packed24VerificationError(
            "ERR_INVALID_UINT8_BYTE",
            f"byte {byte_val} outside UInt8 range 0..255",
        )
    if byte_val >= VALID_PACKED24_CODES:
        raise Packed24VerificationError(
            "ERR_SENTINEL_BYTE_OUT_OF_RANGE",
            f"sentinel byte {byte_val} in reserved range 243..255 rejected fail-closed",
        )
    q = byte_val
    out: list[int] = []
    for _ in range(5):
        out.append(DIGIT_TO_TRIT[q % 3])
        q //= 3
    return (out[0], out[1], out[2], out[3], out[4])


def build_weight_decode_lut243() -> list[tuple[int, int, int, int, int]]:
    """Build the canonical 243-entry 5-trit decode table."""
    return [unpack5_byte(code) for code in range(VALID_PACKED24_CODES)]


def packed24_bytes_for_len(n_trits: int) -> int:
    require_strict_int(n_trits, "n_trits")
    require_ok(n_trits >= 0, "ERR_NEGATIVE_LENGTH", "n_trits must be >= 0")
    return (n_trits + 4) // 5


def twobit_bytes_for_len(n_trits: int) -> int:
    require_strict_int(n_trits, "n_trits")
    require_ok(n_trits >= 0, "ERR_NEGATIVE_LENGTH", "n_trits must be >= 0")
    return (n_trits + 3) // 4


def pack_ternary_matrix(weights: Sequence[Sequence[int]], rows: int, cols: int) -> list[bytes]:
    """Pack a rows x cols ternary matrix into row-major Packed24 byte buffers (zero-padded tail)."""
    require_strict_int(rows, "rows")
    require_strict_int(cols, "cols")
    require_ok(rows > 0 and cols > 0, "ERR_EMPTY_SHAPE", "rows and cols must be > 0")
    require_ok(len(weights) == rows, "ERR_ROW_COUNT_MISMATCH", "row count mismatch")
    row_bytes = packed24_bytes_for_len(cols)
    packed_rows: list[bytes] = []
    for r in range(rows):
        row = weights[r]
        require_ok(len(row) == cols, "ERR_COL_COUNT_MISMATCH", f"row {r} col mismatch")
        buf: list[int] = []
        for blk in range(row_bytes):
            base = blk * 5
            t0 = row[base + 0] if base + 0 < cols else 0
            t1 = row[base + 1] if base + 1 < cols else 0
            t2 = row[base + 2] if base + 2 < cols else 0
            t3 = row[base + 3] if base + 3 < cols else 0
            t4 = row[base + 4] if base + 4 < cols else 0
            buf.append(pack5_trits(t0, t1, t2, t3, t4))
        packed_rows.append(bytes(buf))
    return packed_rows


def validate_scales(scales: Sequence[Fraction], rows: int) -> None:
    require_ok(len(scales) == rows, "ERR_SCALE_LEN_MISMATCH", "scale vector length mismatch")
    for idx, sc in enumerate(scales):
        require_strict_frac(sc, f"scale[{idx}]")
        if sc <= Fraction(0, 1):
            raise Packed24VerificationError(
                "ERR_NONPOSITIVE_SCALE",
                f"row scale[{idx}] = {fmt_q(sc)} must be strictly positive",
            )


def gemv_naive_exact_q(
    weights: Sequence[Sequence[int]],
    scales: Sequence[Fraction],
    x_vec: Sequence[Fraction],
) -> list[Fraction]:
    """Reference naive {-1, 0, +1} exact-Q GEMV."""
    rows = len(weights)
    cols = len(x_vec)
    validate_scales(scales, rows)
    for j, xj in enumerate(x_vec):
        require_strict_frac(xj, f"x[{j}]")
    out: list[Fraction] = []
    for r in range(rows):
        row = weights[r]
        require_ok(len(row) == cols, "ERR_COL_COUNT_MISMATCH", "col mismatch")
        acc = Fraction(0, 1)
        for j in range(cols):
            w = row[j]
            require_strict_int(w, f"W[{r},{j}]")
            if w == 1:
                acc += x_vec[j]
            elif w == -1:
                acc -= x_vec[j]
            elif w == 0:
                pass
            else:
                raise Packed24VerificationError(
                    "ERR_NON_TERNARY_WEIGHT",
                    f"W[{r},{j}] = {w} not in {{-1, 0, +1}}",
                )
        out.append(scales[r] * acc)
    return out


def gemv_packed24_weight_lut_exact_q(
    packed_rows: Sequence[bytes],
    cols: int,
    scales: Sequence[Fraction],
    x_vec: Sequence[Fraction],
    dec_lut: Sequence[tuple[int, int, int, int, int]],
) -> list[Fraction]:
    """Packed24 GEMV using the 243-entry weight-decode LUT with fail-closed sentinel & tail checks."""
    rows = len(packed_rows)
    require_ok(len(x_vec) == cols, "ERR_INPUT_LEN_MISMATCH", "x_vec length mismatch")
    require_ok(len(dec_lut) == VALID_PACKED24_CODES, "ERR_BAD_LUT_SIZE", "dec_lut size != 243")
    validate_scales(scales, rows)
    row_bytes = packed24_bytes_for_len(cols)
    tail_rem = cols % 5
    out: list[Fraction] = []
    for r in range(rows):
        pbuf = packed_rows[r]
        require_ok(len(pbuf) == row_bytes, "ERR_PACKED_ROW_BYTES", "packed row byte count mismatch")
        acc = Fraction(0, 1)
        for blk in range(row_bytes):
            code = pbuf[blk]
            if code >= VALID_PACKED24_CODES:
                raise Packed24VerificationError(
                    "ERR_SENTINEL_BYTE_OUT_OF_RANGE",
                    f"row {r} block {blk} encountered sentinel byte {code} >= 243",
                )
            trits = dec_lut[code]
            base = blk * 5
            if blk == row_bytes - 1 and tail_rem != 0:
                for slot in range(tail_rem, 5):
                    if trits[slot] != 0:
                        raise Packed24VerificationError(
                            "ERR_NONZERO_TAIL_PAD_TRIT",
                            f"row {r} tail slot {slot} has nonzero pad trit {trits[slot]}",
                        )
            limit = 5 if base + 5 <= cols else tail_rem
            for slot in range(limit):
                t = trits[slot]
                if t == 1:
                    acc += x_vec[base + slot]
                elif t == -1:
                    acc -= x_vec[base + slot]
        out.append(scales[r] * acc)
    return out


def build_activation_lut243_exact_q(
    x_vec: Sequence[Fraction],
) -> list[list[Fraction]]:
    """Precompute the 243-entry exact-Q activation sum LUT independently via `unpack5_byte`."""
    cols = len(x_vec)
    for j, xj in enumerate(x_vec):
        require_strict_frac(xj, f"x[{j}]")
    n_blocks = packed24_bytes_for_len(cols)
    act_luts: list[list[Fraction]] = []
    for blk in range(n_blocks):
        base = blk * 5
        xs = [
            x_vec[base + slot] if base + slot < cols else Fraction(0, 1)
            for slot in range(5)
        ]
        table: list[Fraction] = []
        for code in range(VALID_PACKED24_CODES):
            trits = unpack5_byte(code)
            s = Fraction(0, 1)
            for slot in range(5):
                t = trits[slot]
                if t == 1:
                    s += xs[slot]
                elif t == -1:
                    s -= xs[slot]
            table.append(s)
        act_luts.append(table)
    return act_luts


def gemv_packed24_act_lut_exact_q(
    packed_rows: Sequence[bytes],
    cols: int,
    scales: Sequence[Fraction],
    act_luts: Sequence[Sequence[Fraction]],
    dec_lut: Sequence[tuple[int, int, int, int, int]],
) -> list[Fraction]:
    """Packed24 T-MAC style GEMV: 1 table lookup per 5 ternary MACs (`acc += act_luts[blk][code]`)."""
    rows = len(packed_rows)
    validate_scales(scales, rows)
    row_bytes = packed24_bytes_for_len(cols)
    require_ok(len(act_luts) == row_bytes, "ERR_ACT_LUT_BLOCKS", "act_luts block mismatch")
    tail_rem = cols % 5
    out: list[Fraction] = []
    for r in range(rows):
        pbuf = packed_rows[r]
        require_ok(len(pbuf) == row_bytes, "ERR_PACKED_ROW_BYTES", "packed row byte count mismatch")
        acc = Fraction(0, 1)
        for blk in range(row_bytes):
            code = pbuf[blk]
            if code >= VALID_PACKED24_CODES:
                raise Packed24VerificationError(
                    "ERR_SENTINEL_BYTE_OUT_OF_RANGE",
                    f"row {r} block {blk} encountered sentinel byte {code} >= 243",
                )
            if blk == row_bytes - 1 and tail_rem != 0:
                trits = dec_lut[code]
                for slot in range(tail_rem, 5):
                    if trits[slot] != 0:
                        raise Packed24VerificationError(
                            "ERR_NONZERO_TAIL_PAD_TRIT",
                            f"row {r} tail slot {slot} has nonzero pad trit {trits[slot]}",
                        )
            acc += act_luts[blk][code]
        out.append(scales[r] * acc)
    return out


# ============================================================================
# 2. Exact Integer Flow-Cut & Picard-Queyranne `sink_minimal` Cross-Check
# ============================================================================


def solve_exact_maxflow_and_cuts(
    n_nodes: int,
    cap: Sequence[Sequence[int]],
    source: int,
    sink: int,
) -> dict[str, Any]:
    """Edmonds-Karp exact integer max-flow + source_minimal & Picard-Queyranne sink_minimal cuts."""
    require_ok(0 <= source < n_nodes and 0 <= sink < n_nodes and source != sink, "ERR_BAD_TERMINALS", "bad s/t")
    flow = [[0] * n_nodes for _ in range(n_nodes)]
    total_flow = 0
    while True:
        parent = [-1] * n_nodes
        parent[source] = source
        q: deque[int] = deque([source])
        while q and parent[sink] == -1:
            u = q.popleft()
            for v in range(n_nodes):
                res = cap[u][v] - flow[u][v]
                if res > 0 and parent[v] == -1:
                    parent[v] = u
                    q.append(v)
        if parent[sink] == -1:
            break
        push = 1 << 60
        cur = sink
        while cur != source:
            prev = parent[cur]
            rem = cap[prev][cur] - flow[prev][cur]
            if rem < push:
                push = rem
            cur = prev
        cur = sink
        while cur != source:
            prev = parent[cur]
            flow[prev][cur] += push
            flow[cur][prev] -= push
            cur = prev
        total_flow += push

    # Note: convert skew-symmetric residual representation to nonnegative arc flow f[u][v] >= 0
    pos_flow = [[flow[u][v] if flow[u][v] > 0 else 0 for v in range(n_nodes)] for u in range(n_nodes)]

    def has_res_edge(u: int, v: int) -> bool:
        return pos_flow[u][v] < cap[u][v] or pos_flow[v][u] > 0

    # Forward residual BFS -> source_minimal cut
    src_min: set[int] = {source}
    qf: deque[int] = deque([source])
    while qf:
        u = qf.popleft()
        for v in range(n_nodes):
            if v not in src_min and has_res_edge(u, v):
                src_min.add(v)
                qf.append(v)

    # Reverse residual BFS from sink -> Picard-Queyranne sink_minimal cut
    sink_reach: set[int] = {sink}
    qr: deque[int] = deque([sink])
    while qr:
        v = qr.popleft()
        for u in range(n_nodes):
            if u not in sink_reach and has_res_edge(u, v):
                sink_reach.add(u)
                qr.append(u)
    pq_src_side: set[int] = set(range(n_nodes)) - sink_reach

    return {
        "max_flow": total_flow,
        "pos_flow": pos_flow,
        "source_minimal": src_min,
        "sink_minimal_source_side": pq_src_side,
        "sink_minimal_sink_side": sink_reach,
    }


def certify_st_cut_independent(
    n_nodes: int,
    cap: Sequence[Sequence[int]],
    source: int,
    sink: int,
    source_side: set[int],
    claimed_capacity: int,
) -> None:
    """Independent s-t cut capacity certifier failing closed on invalid partition or capacity."""
    if source not in source_side or sink in source_side:
        raise Packed24VerificationError(
            "ERR_INVALID_ST_CUT_CERTIFICATE",
            "source_side must contain source and exclude sink",
        )
    if any(u < 0 or u >= n_nodes for u in source_side):
        raise Packed24VerificationError(
            "ERR_INVALID_ST_CUT_CERTIFICATE",
            "cut vertex index out of bounds",
        )
    true_cap = 0
    for u in source_side:
        for v in range(n_nodes):
            if v not in source_side:
                true_cap += cap[u][v]
    if true_cap != claimed_capacity:
        raise Packed24VerificationError(
            "ERR_INVALID_ST_CUT_CERTIFICATE",
            f"claimed cut capacity {claimed_capacity} != true cut capacity {true_cap}",
        )


# ============================================================================
# 3. Self-AST Purity Gate & Positive / R5 Negative Verification Suite
# ============================================================================


def verify_self_ast_purity(source_path: Path) -> dict[str, Any]:
    src = source_path.read_text(encoding="utf-8")
    tree = ast.parse(src, filename=source_path.name)
    allowed_imports = {
        "__future__",
        "ast",
        "collections",
        "fractions",
        "hashlib",
        "json",
        "pathlib",
        "sys",
        "typing",
    }
    banned_calls = {"float", "complex", "pow", "eval", "exec", "compile", "__import__"}
    float_spec_chars = set("eEfFgG%")
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            for alias in node.names:
                root_mod = alias.name.split(".")[0]
                if root_mod not in allowed_imports:
                    raise Packed24VerificationError("ERR_AST_DISALLOWED_IMPORT", f"{alias.name}@{node.lineno}")
        if isinstance(node, ast.ImportFrom):
            root_mod = (node.module or "").split(".")[0]
            if root_mod not in allowed_imports:
                raise Packed24VerificationError("ERR_AST_DISALLOWED_IMPORT", f"{node.module}@{node.lineno}")
        if isinstance(node, ast.Constant) and isinstance(node.value, (float, complex)):
            raise Packed24VerificationError("ERR_AST_FLOAT_LITERAL", f"line {node.lineno}")
        if isinstance(node, ast.Div):
            raise Packed24VerificationError("ERR_AST_FLOAT_DIV", f"line {node.lineno}")
        if isinstance(node, ast.Pow):
            raise Packed24VerificationError("ERR_AST_POW_OP", f"line {node.lineno}")
        if isinstance(node, ast.Assert):
            raise Packed24VerificationError("ERR_AST_BARE_ASSERT", f"line {node.lineno}")
        if isinstance(node, ast.Call):
            if isinstance(node.func, ast.Name) and node.func.id in banned_calls:
                raise Packed24VerificationError("ERR_AST_BANNED_CALL", f"{node.func.id}@{node.lineno}")
            if isinstance(node.func, ast.Attribute) and node.func.attr in banned_calls:
                raise Packed24VerificationError("ERR_AST_BANNED_ATTR_CALL", f"{node.func.attr}@{node.lineno}")
        if isinstance(node, ast.FormattedValue) and node.format_spec is not None:
            if isinstance(node.format_spec, ast.JoinedStr):
                for part in node.format_spec.values:
                    if isinstance(part, ast.Constant) and isinstance(part.value, str):
                        if any(ch in float_spec_chars for ch in part.value):
                            raise Packed24VerificationError("ERR_AST_FLOAT_FORMAT", f"line {node.lineno}")
    return {
        "ast_float_literals": 0,
        "ast_div_ops": 0,
        "ast_pow_ops": 0,
        "ast_bare_asserts": 0,
        "ast_imports_allowlisted": True,
        "source_sha256": hashlib.sha256(src.encode("utf-8")).hexdigest(),
    }


def run_bijection_and_density_suite() -> dict[str, Any]:
    dec_lut = build_weight_decode_lut243()
    seen_codes: set[int] = set()
    for t0 in DIGIT_TO_TRIT:
        for t1 in DIGIT_TO_TRIT:
            for t2 in DIGIT_TO_TRIT:
                for t3 in DIGIT_TO_TRIT:
                    for t4 in DIGIT_TO_TRIT:
                        code = pack5_trits(t0, t1, t2, t3, t4)
                        seen_codes.add(code)
                        unpacked = dec_lut[code]
                        require_ok(
                            unpacked == (t0, t1, t2, t3, t4),
                            "ERR_BIJECTION_LEFT_INV",
                            f"mismatch at code {code}",
                        )
    require_ok(len(seen_codes) == VALID_PACKED24_CODES, "ERR_BIJECTION_CARD", "expected 243 codes")
    for code in range(VALID_PACKED24_CODES):
        t0, t1, t2, t3, t4 = dec_lut[code]
        require_ok(pack5_trits(t0, t1, t2, t3, t4) == code, "ERR_BIJECTION_RIGHT_INV", f"code {code}")

    sentinel_rejected = 0
    for b in range(VALID_PACKED24_CODES, UINT8_CARDINALITY):
        try:
            unpack5_byte(b)
        except Packed24VerificationError as exc:
            require_ok(exc.code == "ERR_SENTINEL_BYTE_OUT_OF_RANGE", "ERR_WRONG_R5_CODE", exc.code)
            sentinel_rejected += 1
    require_ok(sentinel_rejected == SENTINEL_COUNT, "ERR_SENTINEL_COUNT", f"got {sentinel_rejected}")

    # Arbitrary-N dominance & <= 4 padding verification across 0..1024
    for n in range(0, 1025):
        b5 = packed24_bytes_for_len(n)
        b4 = twobit_bytes_for_len(n)
        require_ok(b5 <= b4, "ERR_BYTE_DOMINANCE", f"N={n}: {b5} > {b4}")
        require_ok(0 <= 5 * b5 - n <= 4, "ERR_TAIL_PAD_BOUND", f"N={n}: pad={5 * b5 - n}")
        require_ok(5 * b5 <= 4 * b4 + 4, "ERR_RATIO_PAD_BOUND", f"N={n}: 5*{b5} > 4*{b4}+4")

    # Production LLM & fair mutually-aligned lcm(160,128)=640 ternary weight matrix footprints
    layer_footprints: list[dict[str, Any]] = []
    for name, r_dim, c_dim in (
        ("q_proj_4096x4096", 4096, 4096),
        ("aligned_640_4096x5120", 4096, 5120),
        ("aligned_640_4096x6400", 4096, 6400),
        ("gate_proj_11008x4096", 11008, 4096),
        ("down_proj_4096x11008", 4096, 11008),
        ("up_proj_14336x4096", 14336, 4096),
        ("down_proj_4096x14336", 4096, 14336),
    ):
        total_trits = r_dim * c_dim
        flat_p24 = packed24_bytes_for_len(total_trits)
        flat_2bit = twobit_bytes_for_len(total_trits)
        row_p24 = r_dim * packed24_bytes_for_len(c_dim)
        row_2bit = r_dim * twobit_bytes_for_len(c_dim)
        flat_ratio = frac_div(Fraction(flat_p24, 1), Fraction(flat_2bit, 1))
        row_ratio = frac_div(Fraction(row_p24, 1), Fraction(row_2bit, 1))
        require_ok(flat_p24 < flat_2bit and row_p24 < row_2bit, "ERR_FOOTPRINT", name)
        if c_dim % 20 == 0:
            require_ok(row_ratio == Fraction(4, 5), "ERR_ALIGNED_LAYER_RATIO", f"{name}: {fmt_q(row_ratio)}")
            require_ok(flat_ratio == Fraction(4, 5), "ERR_ALIGNED_FLAT_RATIO", f"{name}: {fmt_q(flat_ratio)}")
        layer_footprints.append(
            {
                "layer": name,
                "rows": r_dim,
                "cols": c_dim,
                "flat_packed24_bytes": flat_p24,
                "flat_twobit_bytes": flat_2bit,
                "flat_ratio_q": fmt_q(flat_ratio),
                "row_packed24_bytes": row_p24,
                "row_twobit_bytes": row_2bit,
                "row_ratio_q": fmt_q(row_ratio),
            }
        )

    bpt_p24 = Fraction(8, 5)
    bpt_2bit = Fraction(2, 1)
    ratio_aligned = frac_div(bpt_p24, bpt_2bit)
    savings_aligned = Fraction(1, 1) - ratio_aligned
    require_ok(ratio_aligned == Fraction(4, 5), "ERR_ALIGNED_RATIO", fmt_q(ratio_aligned))
    require_ok(savings_aligned == Fraction(1, 5), "ERR_ALIGNED_SAVINGS", fmt_q(savings_aligned))

    return {
        "valid_codes_verified": VALID_PACKED24_CODES,
        "sentinel_codes_rejected": sentinel_rejected,
        "bits_per_trit_packed24_q": fmt_q(bpt_p24),
        "bits_per_trit_twobit_q": fmt_q(bpt_2bit),
        "aligned_byte_ratio_q": fmt_q(ratio_aligned),
        "aligned_byte_reduction_q": fmt_q(savings_aligned),
        "arbitrary_n_checked": 1025,
        "layer_footprints": layer_footprints,
    }


def run_gemv_exact_q_suite() -> dict[str, Any]:
    dec_lut = build_weight_decode_lut243()
    shapes: tuple[tuple[int, int], ...] = (
        (32, 65),   # aligned 5*13 -> exact 13 bytes vs 17 bytes, flat 2080 trits -> 416 vs 520 bytes (-20%)
        (24, 60),   # exact 20-aligned cols: 12 bytes/row vs 15 bytes/row (exact 4/5 = -20.0%!)
        (19, 64),   # tail-padded cols % 5 == 4 (1 pad trit)
        (17, 53),   # tail-padded cols % 5 == 3 (2 pad trits)
    )
    total_rows_checked = 0
    total_macs_checked = 0
    aligned_p24_bytes = 0
    aligned_2bit_bytes = 0
    digest_acc = hashlib.sha256()

    for seed_idx, seed in enumerate(SEEDS_15):
        rng = SplitMix64(seed)
        rows, cols = shapes[seed_idx % len(shapes)]
        weights = [
            [DIGIT_TO_TRIT[rng.next_mod(3)] for _ in range(cols)]
            for _ in range(rows)
        ]
        scales = [
            Fraction(1 + rng.next_mod(31), 8 * (1 + rng.next_mod(7)))
            for _ in range(rows)
        ]
        x_vec = [
            Fraction(rng.next_mod(41) - 20, 1 + rng.next_mod(9))
            for _ in range(cols)
        ]
        packed_rows = pack_ternary_matrix(weights, rows, cols)
        act_luts = build_activation_lut243_exact_q(x_vec)

        y_naive = gemv_naive_exact_q(weights, scales, x_vec)
        y_wlut = gemv_packed24_weight_lut_exact_q(packed_rows, cols, scales, x_vec, dec_lut)
        y_alut = gemv_packed24_act_lut_exact_q(packed_rows, cols, scales, act_luts, dec_lut)

        require_ok(y_naive == y_wlut, "ERR_WLUT_PARITY_MISMATCH", f"seed_idx={seed_idx}")
        require_ok(y_naive == y_alut, "ERR_LUT_PARITY_MISMATCH", f"seed_idx={seed_idx}")

        if cols % 20 == 0:
            p24_b = rows * packed24_bytes_for_len(cols)
            two_b = rows * twobit_bytes_for_len(cols)
            require_ok(5 * p24_b == 4 * two_b, "ERR_EXACT_20PCT_ROW_BYTES", f"seed_idx={seed_idx}")
            aligned_p24_bytes += p24_b
            aligned_2bit_bytes += two_b

        for y_val in y_naive:
            digest_acc.update(f"{y_val.numerator}/{y_val.denominator};".encode("utf-8"))
        total_rows_checked += rows
        total_macs_checked += rows * cols

    require_ok(
        aligned_p24_bytes > 0 and aligned_2bit_bytes > 0,
        "ERR_ALIGNED_BYTES_NONPOSITIVE",
        "expected positive aligned byte counts",
    )
    require_ok(5 * aligned_p24_bytes == 4 * aligned_2bit_bytes, "ERR_ALIGNED_TOTAL_RATIO", "4:5 failed")
    return {
        "seeds_verified": len(SEEDS_15),
        "total_output_rows_verified": total_rows_checked,
        "total_ternary_macs_verified": total_macs_checked,
        "aligned_packed24_bytes": aligned_p24_bytes,
        "aligned_twobit_bytes": aligned_2bit_bytes,
        "aligned_memory_ratio_q": fmt_q(frac_div(Fraction(aligned_p24_bytes, 1), Fraction(aligned_2bit_bytes, 1))),
        "exact_q_outputs_sha256": digest_acc.hexdigest(),
    }


def shared_pred_cut_cost(
    source_side: set[str],
    pred_pairs: Sequence[tuple[str, str]],
    weight: int,
) -> int:
    """Exact shared-predicate cut cost: charges `weight` iff any `(u, v)` has `u in S` and `v not in S`."""
    require_strict_int(weight, "weight")
    require_ok(weight >= 0, "ERR_NEG_WEIGHT", "weight must be >= 0")
    for u, v in pred_pairs:
        if u in source_side and v not in source_side:
            return weight
    return 0


def directed_cut_capacity(
    source_side: set[str],
    arcs: Sequence[tuple[str, str, int]],
) -> int:
    """Exact directed cut capacity across `source_side -> V \\ source_side`."""
    total = 0
    for u, v, cap in arcs:
        require_strict_int(cap, "cap")
        require_ok(cap >= 0, "ERR_NEG_CAP", "cap must be >= 0")
        if u in source_side and v not in source_side:
            total += cap
    return total


# Concrete 4x5 (20-cell) 2-sided collar Sokoban room matching Lean `roomIII14Geom` (`T_B4b`):
# Row 0 (0..4):   interior (0,1,2,3,4)
# Row 1 (5..9):   interior (5,6), inc0 (7), blk0 (8), inc1 (9)
# Row 2 (10..14): blk1 (10), inc2 (11), blk2 (12), interior (13,14)
# Row 3 (15..19): walls (15,16,18,19) framing dead-end exterior drain alcove (17)
ROOM_III14_ROWS: int = 4
ROOM_III14_COLS: int = 5
ROOM_III14_WALLS: frozenset[int] = frozenset({15, 16, 18, 19})
ROOM_III14_ZONES: dict[int, str] = {
    0: "interior",
    1: "interior",
    2: "interior",
    3: "interior",
    4: "interior",
    5: "interior",
    6: "interior",
    7: "inc0",
    8: "blk0",
    9: "inc1",
    10: "blk1",
    11: "inc2",
    12: "blk2",
    13: "interior",
    14: "interior",
    15: "exterior",
    16: "exterior",
    17: "exterior",
    18: "exterior",
    19: "exterior",
}
ROOM_III14_COLLAR_ZONES: frozenset[str] = frozenset({"inc0", "blk0", "inc1", "blk1", "inc2", "blk2"})
ROOM_III14_INIT_PLAYER: int = 7
ROOM_III14_INIT_BOXES: frozenset[int] = frozenset({0, 1, 2, 3, 5, 8, 9, 10, 12})
ROOM_III14_DEFICIT10_BOXES: frozenset[int] = frozenset({0, 1, 2, 3, 4, 5, 8, 9, 10, 12})
ROOM_III14_BUDGET_M: int = 9


def room_iii14_step_cell(cell: int, dr: int, dc: int) -> int | None:
    """Return cardinal neighbor cell index inside 4x5 `roomIII14Geom` if non-wall, else None."""
    r = cell // ROOM_III14_COLS
    c = cell % ROOM_III14_COLS
    nr = r + dr
    nc = c + dc
    if 0 <= nr < ROOM_III14_ROWS and 0 <= nc < ROOM_III14_COLS:
        nxt = nr * ROOM_III14_COLS + nc
        if nxt not in ROOM_III14_WALLS:
            return nxt
    return None


def bedrock_zone_counts(boxes: frozenset[int]) -> dict[str, int]:
    counts: dict[str, int] = {
        "interior": 0,
        "inc0": 0,
        "blk0": 0,
        "inc1": 0,
        "blk1": 0,
        "inc2": 0,
        "blk2": 0,
        "exterior": 0,
    }
    for b in boxes:
        require_ok(
            b in ROOM_III14_ZONES and b not in ROOM_III14_WALLS,
            "ERR_BOX_ON_WALL_OR_OOB",
            f"invalid box cell {b}",
        )
        counts[ROOM_III14_ZONES[b]] += 1
    return counts


def bedrock_collar_and_phi(boxes: frozenset[int]) -> tuple[int, int, int]:
    """Return exact `(k_in, collar, phi)` where `phi = k_in + collar`."""
    z = bedrock_zone_counts(boxes)
    k_in = z["interior"]
    collar = z["inc0"] + z["blk0"] + z["inc1"] + z["blk1"] + z["inc2"] + z["blk2"]
    return (k_in, collar, k_in + collar)


def generate_legal_sokoban_moves(
    player: int,
    boxes: frozenset[int],
) -> list[tuple[str, int, frozenset[int]]]:
    """Generate all legal 4-directional Sokoban walks and box pushes from `(player, boxes)`."""
    require_ok(
        player in ROOM_III14_ZONES and player not in ROOM_III14_WALLS and player not in boxes,
        "ERR_INVALID_SOKOBAN_STATE",
        f"invalid player cell {player}",
    )
    moves: list[tuple[str, int, frozenset[int]]] = []
    for dr, dc in ((-1, 0), (1, 0), (0, -1), (0, 1)):
        nxt = room_iii14_step_cell(player, dr, dc)
        if nxt is None:
            continue
        if nxt not in boxes:
            moves.append(("walk", nxt, boxes))
        else:
            dst = room_iii14_step_cell(nxt, dr, dc)
            if dst is not None and dst not in boxes:
                nxt_boxes = (boxes - {nxt}) | {dst}
                moves.append(("push", nxt, nxt_boxes))
    return moves


def verify_bedrock_transition_conservation(
    cur_boxes: frozenset[int],
    nxt_boxes: frozenset[int],
    budget_m: int,
) -> tuple[int, int]:
    """Verify exact box conservation and monotone collar potential `Phi(s') <= Phi(s) <= M`."""
    if len(nxt_boxes) != len(cur_boxes):
        raise Packed24VerificationError(
            "ERR_CONSERVATION_BREACH",
            f"total box count changed {len(cur_boxes)} -> {len(nxt_boxes)}",
        )
    _, _, phi_cur = bedrock_collar_and_phi(cur_boxes)
    k_in_nxt, collar_nxt, phi_nxt = bedrock_collar_and_phi(nxt_boxes)
    if phi_nxt > phi_cur:
        raise Packed24VerificationError(
            "ERR_CONSERVATION_BREACH",
            f"bedrock potential increased {phi_cur} -> {phi_nxt}",
        )
    if phi_nxt > budget_m or collar_nxt > budget_m - k_in_nxt:
        raise Packed24VerificationError(
            "ERR_CONSERVATION_BREACH",
            f"collar/budget bound exceeded: kIn={k_in_nxt}, collar={collar_nxt}, M={budget_m}",
        )
    return (phi_cur, phi_nxt)


def run_flow_cut_and_conservation_suite() -> dict[str, Any]:
    """Verify Theorem Family B across 15 seeded directed graphs, Lawler gadget, & concrete Sokoban BFS."""
    n_nodes = 8
    source, sink = 0, 7
    strict_pq_expansions = 0
    min_cuts_enumerated = 0

    for seed in SEEDS_15:
        rng = SplitMix64(seed ^ 0xA5A5A5A5A5A5A5A5)
        cap = [[0] * n_nodes for _ in range(n_nodes)]
        for u in range(n_nodes):
            for v in range(n_nodes):
                if u != v and u != sink and v != source:
                    # Sparse capacities creating zero-capacity / plateau internal bottlenecks
                    if rng.next_mod(5) < 3:
                        cap[u][v] = rng.next_mod(4)

        res = solve_exact_maxflow_and_cuts(n_nodes, cap, source, sink)
        mf = res["max_flow"]
        src_min = res["source_minimal"]
        pq_src = res["sink_minimal_source_side"]
        pq_sink = res["sink_minimal_sink_side"]

        certify_st_cut_independent(n_nodes, cap, source, sink, src_min, mf)
        certify_st_cut_independent(n_nodes, cap, source, sink, pq_src, mf)
        require_ok(src_min.issubset(pq_src), "ERR_PQ_INCLUSION", "src_min not subset of pq_src")
        if len(src_min) < len(pq_src):
            strict_pq_expansions += 1

        # Exhaustively enumerate all 2^(n-2) = 64 s-t cuts to verify weak duality & PQ lattice bounds!
        internal_nodes = [v for v in range(n_nodes) if v not in (source, sink)]
        for mask in range(1 << len(internal_nodes)):
            cand_src = {source}
            for bit_i, node in enumerate(internal_nodes):
                if (mask >> bit_i) & 1:
                    cand_src.add(node)
            cut_c = sum(
                cap[u][v]
                for u in cand_src
                for v in range(n_nodes)
                if v not in cand_src
            )
            require_ok(mf <= cut_c, "ERR_WEAK_DUALITY_VIOLATED", f"{mf} > {cut_c}")
            if cut_c == mf:
                min_cuts_enumerated += 1
                cand_sink = set(range(n_nodes)) - cand_src
                require_ok(src_min.issubset(cand_src), "ERR_SRC_MIN_EXTREMALITY", "not source-minimal")
                require_ok(cand_src.issubset(pq_src), "ERR_PQ_SOURCE_MAXIMAL", "not source-maximal")
                require_ok(pq_sink.issubset(cand_sink), "ERR_PQ_SINK_MINIMAL", "not sink-minimal")

    # Explicitly assert non-vacuous PQ min-cut enumeration and strict lattice separation.
    require_ok(
        min_cuts_enumerated >= len(SEEDS_15),
        "ERR_MIN_CUTS_TOO_FEW",
        f"expected >= {len(SEEDS_15)} min-cuts, got {min_cuts_enumerated}",
    )
    require_ok(
        strict_pq_expansions >= 1,
        "ERR_PQ_NO_STRICT_SEPARATION",
        f"expected >= 1 strict PQ separation, got {strict_pq_expansions}",
    )

    # Lawler 2-node shared-predicate hyperedge cross-pair obstruction evaluated via cut functions.
    pred_w, big_m = 10, 1000
    base_source_side = {"s", "u1", "v1"}
    pred_pairs = (("u1", "v1"), ("u2", "v2"))
    orig_cost = shared_pred_cut_cost(base_source_side, pred_pairs, pred_w)
    gadget_arcs = (
        ("u1", "pred_in", big_m),
        ("u2", "pred_in", big_m),
        ("pred_in", "pred_out", pred_w),
        ("pred_out", "v1", big_m),
        ("pred_out", "v2", big_m),
    )
    gadget_costs: list[int] = []
    for in_src in (False, True):
        for out_src in (False, True):
            aug_s = set(base_source_side)
            if in_src:
                aug_s.add("pred_in")
            if out_src:
                aug_s.add("pred_out")
            gadget_costs.append(directed_cut_capacity(aug_s, gadget_arcs))
    min_gadget = min(gadget_costs)
    require_ok(len(gadget_costs) == 4, "ERR_LAWLER_PLACEMENTS", "expected 4 placements")
    require_ok(orig_cost == 0 and min_gadget == pred_w, "ERR_LAWLER_COUNTEREXAMPLE", f"got {orig_cost}/{min_gadget}")

    # Real concrete 2D Sokoban 2-sided collar state-transition BFS on `roomIII14Geom` (M = 9).
    init_k_in, init_collar, init_phi = bedrock_collar_and_phi(ROOM_III14_INIT_BOXES)
    require_ok(
        init_k_in == 5 and init_collar == 4 and init_phi == ROOM_III14_BUDGET_M,
        "ERR_INIT_COLLAR_STATE",
        f"got kIn={init_k_in}, collar={init_collar}, phi={init_phi}",
    )
    start_state = (ROOM_III14_INIT_PLAYER, ROOM_III14_INIT_BOXES)
    visited: set[tuple[int, frozenset[int]]] = {start_state}
    q_soko: deque[tuple[int, frozenset[int]]] = deque([start_state])
    walk_transitions = 0
    conserving_push_transitions = 0
    consuming_push_transitions = 0
    min_reachable_phi = init_phi
    max_reachable_phi = init_phi
    while q_soko:
        cur_player, cur_boxes = q_soko.popleft()
        for kind, nxt_player, nxt_boxes in generate_legal_sokoban_moves(cur_player, cur_boxes):
            phi_cur, phi_nxt = verify_bedrock_transition_conservation(
                cur_boxes, nxt_boxes, ROOM_III14_BUDGET_M
            )
            if kind == "walk":
                walk_transitions += 1
            elif phi_nxt == phi_cur:
                conserving_push_transitions += 1
            else:
                consuming_push_transitions += 1
            if phi_nxt < min_reachable_phi:
                min_reachable_phi = phi_nxt
            if phi_nxt > max_reachable_phi:
                max_reachable_phi = phi_nxt
            nxt_state = (nxt_player, nxt_boxes)
            if nxt_state not in visited:
                visited.add(nxt_state)
                q_soko.append(nxt_state)

    # Non-vacuity and concrete deficit-target unreachability gates:
    deficit_k_in, deficit_collar, deficit_phi = bedrock_collar_and_phi(ROOM_III14_DEFICIT10_BOXES)
    require_ok(deficit_phi == 10 and deficit_k_in + deficit_collar == 10, "ERR_DEFICIT_SETUP", "bad deficit target")
    require_ok(len(visited) >= 20, "ERR_SOKOBAN_TRIVIAL_GRAPH", f"only {len(visited)} states")
    require_ok(conserving_push_transitions >= 1, "ERR_NO_CONSERVING_PUSHES", "0 conserving pushes")
    require_ok(consuming_push_transitions >= 1, "ERR_NO_CONSUMING_PUSHES", "0 consuming pushes")
    require_ok(
        min_reachable_phi == 8 and max_reachable_phi == ROOM_III14_BUDGET_M,
        "ERR_PHI_RANGE_UNEXPECTED",
        f"got [{min_reachable_phi}, {max_reachable_phi}]",
    )
    require_ok(
        all(boxes != ROOM_III14_DEFICIT10_BOXES for _, boxes in visited),
        "ERR_CONSERVATION_BREACH",
        "10-box deficit board was reached!",
    )

    return {
        "graphs_verified": len(SEEDS_15),
        "exhaustive_min_cuts_verified": min_cuts_enumerated,
        "strict_pq_lattice_separations": strict_pq_expansions,
        "lawler_true_cost": orig_cost,
        "lawler_min_gadget_cost": min_gadget,
        "lawler_all_4_placement_costs": gadget_costs,
        "conservation_board": "roomIII14Geom_4x5_M9",
        "conservation_reachable_states": len(visited),
        "conservation_walk_transitions": walk_transitions,
        "conservation_conserving_pushes": conserving_push_transitions,
        "conservation_consuming_pushes": consuming_push_transitions,
        "conservation_min_reachable_phi": min_reachable_phi,
        "conservation_max_reachable_phi": max_reachable_phi,
        "conservation_deficit10_unreachable": True,
    }


# ============================================================================
# 4. Deterministic Cross-Language C11 <-> Python Golden Parity Vectors
# ============================================================================

GOLDEN_PARITY_SHAPES: tuple[tuple[int, int], ...] = (
    (16, 640),  # lcm(160, 128) = 640 exact aligned
    (13, 163),  # N % 5 == 3 != 0, N % 128 == 35 != 0, > 160
    (11, 129),  # N % 5 == 4 != 0, N % 128 == 1 != 0, < 160
    (9, 7),     # tiny edge length (N % 5 == 2, N % 128 == 7)
    (1, 1),     # minimal 1x1 edge length (x[0] = -128)
    (0, 5),     # zero-row boundary
    (5, 0),     # zero-col boundary
)
GOLDEN_SEED_BASE: int = 0x5041434B45443234
GOLDEN_SEED_STRIDE: int = 0x9E3779B97F4A7C15


def build_golden_parity_payload() -> dict[str, Any]:
    """Generate deterministic int8->Packed24->int32 golden vectors matching `packed24_lut.c` bit-for-bit."""
    dec_lut = build_weight_decode_lut243()
    cases: list[dict[str, Any]] = []
    for case_idx, (rows, cols) in enumerate(GOLDEN_PARITY_SHAPES):
        seed = (GOLDEN_SEED_BASE ^ (((case_idx + 1) * GOLDEN_SEED_STRIDE) & MASK64)) & MASK64
        rng = SplitMix64(seed)
        weights = [
            [DIGIT_TO_TRIT[rng.next_mod(3)] for _ in range(cols)]
            for _ in range(rows)
        ]
        x_int: list[int] = []
        for c in range(cols):
            raw = rng.next_u64() & 0xFF
            if c == 0:
                x_int.append(-128)
            elif c == 1:
                x_int.append(127)
            else:
                x_int.append(raw - 128)

        row_bytes = packed24_bytes_for_len(cols)
        packed_flat = bytearray()
        packed_rows: list[bytes] = []
        for r in range(rows):
            row = weights[r]
            buf = bytearray()
            for blk in range(row_bytes):
                base = blk * 5
                t0 = row[base + 0] if base + 0 < cols else 0
                t1 = row[base + 1] if base + 1 < cols else 0
                t2 = row[base + 2] if base + 2 < cols else 0
                t3 = row[base + 3] if base + 3 < cols else 0
                t4 = row[base + 4] if base + 4 < cols else 0
                buf.append(pack5_trits(t0, t1, t2, t3, t4))
            b_row = bytes(buf)
            packed_rows.append(b_row)
            packed_flat.extend(b_row)

        if rows > 0 and cols > 0:
            x_q = [Fraction(v, 1) for v in x_int]
            scales_1 = [Fraction(1, 1)] * rows
            y_naive_q = gemv_naive_exact_q(weights, scales_1, x_q)
            y_wlut_q = gemv_packed24_weight_lut_exact_q(packed_rows, cols, scales_1, x_q, dec_lut)
            act_luts = build_activation_lut243_exact_q(x_q)
            y_alut_q = gemv_packed24_act_lut_exact_q(packed_rows, cols, scales_1, act_luts, dec_lut)
            require_ok(y_naive_q == y_wlut_q and y_naive_q == y_alut_q, "ERR_GOLDEN_INTERNAL", f"case {case_idx}")
            y_i32 = [v.numerator for v in y_naive_q]
            for v in y_naive_q:
                require_ok(v.denominator == 1, "ERR_GOLDEN_NOT_INT", "expected integer output")
        else:
            y_i32 = [0] * rows

        cases.append(
            {
                "case_idx": case_idx,
                "rows": rows,
                "cols": cols,
                "packed24_row_bytes": row_bytes,
                "packed24_hex": packed_flat.hex(),
                "y_i32": y_i32,
            }
        )

    # Verify all 13 sentinel bytes 243..255 fail closed across BOTH weight-LUT and act-LUT
    sentinel_rc: list[int] = []
    x_s = [Fraction(-128, 1), Fraction(127, 1), Fraction(0, 1), Fraction(-1, 1), Fraction(1, 1)]
    act_s = build_activation_lut243_exact_q(x_s)
    for bad_byte in range(VALID_PACKED24_CODES, UINT8_CARDINALITY):
        caught_w = False
        caught_a = False
        try:
            gemv_packed24_weight_lut_exact_q([bytes([bad_byte])], 5, [Fraction(1, 1)], x_s, dec_lut)
        except Packed24VerificationError as exc:
            require_ok(exc.code == "ERR_SENTINEL_BYTE_OUT_OF_RANGE", "ERR_GOLDEN_SENTINEL", exc.code)
            caught_w = True
        try:
            gemv_packed24_act_lut_exact_q([bytes([bad_byte])], 5, [Fraction(1, 1)], act_s, dec_lut)
        except Packed24VerificationError as exc:
            require_ok(exc.code == "ERR_SENTINEL_BYTE_OUT_OF_RANGE", "ERR_GOLDEN_SENTINEL", exc.code)
            caught_a = True
        require_ok(caught_w and caught_a, "ERR_GOLDEN_SENTINEL_ESCAPE", f"byte {bad_byte}")
        sentinel_rc.append(-1)

    golden_doc = {
        "schema": "soko_packed24_transfer.golden_parity.v1",
        "cases": cases,
        "sentinel_rc_243_255": sentinel_rc,
    }
    canon_bytes = json.dumps(golden_doc, sort_keys=True, separators=(",", ":")).encode("utf-8")
    golden_doc["golden_parity_sha256"] = hashlib.sha256(canon_bytes).hexdigest()
    return golden_doc


def run_r5_negative_controls() -> list[dict[str, str]]:
    """Execute 9 domain-valid negative controls and require each to fail closed with its exact code."""
    dec_lut = build_weight_decode_lut243()
    controls_passed: list[dict[str, str]] = []

    def expect_fail(ctrl_id: str, expected_code: str, fn: Any) -> None:
        caught_code: str | None = None
        try:
            fn()
        except Packed24VerificationError as exc:
            caught_code = exc.code
        require_ok(
            caught_code == expected_code,
            "ERR_R5_CONTROL_ESCAPED",
            f"{ctrl_id} expected {expected_code}, got {caught_code}",
        )
        controls_passed.append({"control_id": ctrl_id, "caught_code": expected_code})

    # R5_01: All 13 sentinel bytes 243..255 injected into BOTH weight-LUT and activation-LUT GEMV
    def _ctrl_sentinel() -> None:
        x_q = [Fraction(3, 2)] * 5
        sc_q = [Fraction(1, 1)]
        act_luts = build_activation_lut243_exact_q(x_q)
        for bad_byte in range(VALID_PACKED24_CODES, UINT8_CARDINALITY):
            caught_w = False
            caught_a = False
            try:
                gemv_packed24_weight_lut_exact_q([bytes([bad_byte])], 5, sc_q, x_q, dec_lut)
            except Packed24VerificationError as exc:
                require_ok(exc.code == "ERR_SENTINEL_BYTE_OUT_OF_RANGE", "ERR_WRONG_SENTINEL_CODE", exc.code)
                caught_w = True
            try:
                gemv_packed24_act_lut_exact_q([bytes([bad_byte])], 5, sc_q, act_luts, dec_lut)
            except Packed24VerificationError as exc:
                require_ok(exc.code == "ERR_SENTINEL_BYTE_OUT_OF_RANGE", "ERR_WRONG_SENTINEL_CODE", exc.code)
                caught_a = True
            require_ok(caught_w and caught_a, "ERR_SENTINEL_ESCAPED", f"byte {bad_byte} escaped")
        # Raise canonical sentinel error on byte 243 to register R5_01 code
        gemv_packed24_act_lut_exact_q([bytes([243])], 5, sc_q, act_luts, dec_lut)

    expect_fail("R5_01_SENTINEL_BYTES_243_255", "ERR_SENTINEL_BYTE_OUT_OF_RANGE", _ctrl_sentinel)

    # R5_02: Corrupted 243-entry activation LUT entry (`+1` perturbation on code 227)
    def _ctrl_corrupted_lut() -> None:
        w = [[1, -1, 0, 1, 1]]  # code = 2 + 0 + 9 + 54 + 162 = 227
        sc = [Fraction(5, 4)]
        x_q = [Fraction(2, 3), Fraction(-5, 7), Fraction(11, 4), Fraction(3, 5), Fraction(7, 2)]
        p_rows = pack_ternary_matrix(w, 1, 5)
        bad_act_luts = build_activation_lut243_exact_q(x_q)
        target_code = p_rows[0][0]
        require_ok(target_code == 227, "ERR_R5_SETUP", f"expected code 227, got {target_code}")
        bad_act_luts[0][target_code] += Fraction(1, 1)
        y_ref = gemv_naive_exact_q(w, sc, x_q)
        y_bad = gemv_packed24_act_lut_exact_q(p_rows, 5, sc, bad_act_luts, dec_lut)
        require_ok(y_ref == y_bad, "ERR_LUT_PARITY_MISMATCH", "corrupted LUT diverged from exact GEMV")

    expect_fail("R5_02_CORRUPTED_LUT_ENTRY", "ERR_LUT_PARITY_MISMATCH", _ctrl_corrupted_lut)

    # R5_03: Wrong rational per-channel scale (`alpha + 1/1000000`)
    def _ctrl_wrong_scale() -> None:
        w = [[1, 0, -1, 1, -1]]
        sc_true = [Fraction(3, 8)]
        sc_wrong = [Fraction(3, 8) + Fraction(1, 1_000_000)]
        x_q = [Fraction(5, 1), Fraction(2, 1), Fraction(1, 1), Fraction(4, 1), Fraction(1, 1)]
        p_rows = pack_ternary_matrix(w, 1, 5)
        y_ref = gemv_naive_exact_q(w, sc_true, x_q)
        y_wrong = gemv_packed24_weight_lut_exact_q(p_rows, 5, sc_wrong, x_q, dec_lut)
        require_ok(y_ref == y_wrong, "ERR_SCALE_MISMATCH", "wrong scale diverged from exact GEMV")

    expect_fail("R5_03_WRONG_RATIONAL_SCALE", "ERR_SCALE_MISMATCH", _ctrl_wrong_scale)

    # R5_04: Non-ternary weight `+2` rejected at pack time
    expect_fail(
        "R5_04_NON_TERNARY_WEIGHT_2",
        "ERR_NON_TERNARY_WEIGHT",
        lambda: pack_ternary_matrix([[1, 0, 2, -1, 0]], 1, 5),
    )

    # R5_05: Nonzero tail-padding trit in valid code (< 243) rejected in BOTH weight-LUT and act-LUT
    def _ctrl_bad_tail_pad() -> None:
        # cols = 3 -> slots 3 and 4 MUST be 0 (digit 1), but we pack slot 4 = +1!
        bad_code = pack5_trits(1, -1, 0, 0, 1)
        x_q = [Fraction(1, 1), Fraction(2, 1), Fraction(3, 1)]
        sc_q = [Fraction(1, 1)]
        caught_w = False
        try:
            gemv_packed24_weight_lut_exact_q([bytes([bad_code])], 3, sc_q, x_q, dec_lut)
        except Packed24VerificationError as exc:
            require_ok(exc.code == "ERR_NONZERO_TAIL_PAD_TRIT", "ERR_WRONG_TAIL_CODE", exc.code)
            caught_w = True
        require_ok(caught_w, "ERR_TAIL_PAD_ESCAPED_WLUT", "weight-LUT failed to catch tail pad")
        act_luts = build_activation_lut243_exact_q(x_q)
        gemv_packed24_act_lut_exact_q([bytes([bad_code])], 3, sc_q, act_luts, dec_lut)

    expect_fail("R5_05_NONZERO_TAIL_PAD_TRIT", "ERR_NONZERO_TAIL_PAD_TRIT", _ctrl_bad_tail_pad)

    # R5_06: Non-positive row scale rejected
    expect_fail(
        "R5_06_NONPOSITIVE_SCALE",
        "ERR_NONPOSITIVE_SCALE",
        lambda: gemv_naive_exact_q([[1, 0, -1]], [Fraction(0, 1)], [Fraction(1, 1)] * 3),
    )

    # R5_07: Out-of-UInt8 byte `256` rejected
    expect_fail(
        "R5_07_OUT_OF_UINT8_BYTE",
        "ERR_INVALID_UINT8_BYTE",
        lambda: unpack5_byte(256),
    )

    # R5_08: Spoofed s-t cut capacity / invalid terminal partition rejected
    expect_fail(
        "R5_08_SPOOFED_CUT_CERTIFICATE",
        "ERR_INVALID_ST_CUT_CERTIFICATE",
        lambda: certify_st_cut_independent(
            4,
            [[0, 3, 0, 0], [0, 0, 2, 0], [0, 0, 0, 5], [0, 0, 0, 0]],
            0,
            3,
            {0, 1},
            1,
        ),
    )

    # R5_09: Illegal box-creation AND illegal exterior->collar teleport both caught.
    def _ctrl_conservation_breach() -> None:
        # 1. Illegal box creation (9 -> 10 boxes, Phi: 9 -> 10)
        caught_create = False
        try:
            verify_bedrock_transition_conservation(
                ROOM_III14_INIT_BOXES, ROOM_III14_DEFICIT10_BOXES, ROOM_III14_BUDGET_M
            )
        except Packed24VerificationError as exc:
            require_ok(exc.code == "ERR_CONSERVATION_BREACH", "ERR_WRONG_CONS_CODE", exc.code)
            caught_create = True
        require_ok(caught_create, "ERR_CONSERVATION_CREATE_ESCAPED", "box creation escaped")
        # 2. Illegal exterior->collar teleport (constant 9 total boxes, but Phi increases 8 -> 9!)
        after_drain = (ROOM_III14_INIT_BOXES - {12}) | {17}
        verify_bedrock_transition_conservation(
            after_drain, ROOM_III14_INIT_BOXES, ROOM_III14_BUDGET_M
        )

    expect_fail(
        "R5_09_CONSERVATION_ILLEGAL_TELEPORT",
        "ERR_CONSERVATION_BREACH",
        _ctrl_conservation_breach,
    )

    return controls_passed


def main(argv: Sequence[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    dump_golden = False
    for arg in args:
        if arg == "--selftest":
            pass
        elif arg == "--dump-golden":
            dump_golden = True
        else:
            raise Packed24VerificationError("ERR_UNKNOWN_CLI_ARG", f"unsupported flag: {arg}")

    if dump_golden:
        golden_doc = build_golden_parity_payload()
        sys.stdout.write(json.dumps(golden_doc, indent=2, sort_keys=True) + "\n")
        return 0

    ast_audit = verify_self_ast_purity(Path(__file__).resolve())
    bijection_summary = run_bijection_and_density_suite()
    gemv_summary = run_gemv_exact_q_suite()
    flow_summary = run_flow_cut_and_conservation_suite()
    golden_doc = build_golden_parity_payload()
    r5_controls = run_r5_negative_controls()

    payload = {
        "schema": "soko.formal.packed24_exact_q.v2",
        "status": "PASS",
        "ast_purity": ast_audit,
        "packed24_bijection_and_density": bijection_summary,
        "packed24_lut_gemv_exact_q": gemv_summary,
        "flow_cut_and_conservation": flow_summary,
        "golden_parity": {
            "cases_verified": len(golden_doc["cases"]),
            "sentinel_codes_rejected": len(golden_doc["sentinel_rc_243_255"]),
            "golden_parity_sha256": golden_doc["golden_parity_sha256"],
        },
        "r5_negative_controls_count": len(r5_controls),
        "r5_negative_controls": r5_controls,
    }
    canonical_bytes = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    payload["payload_sha256"] = hashlib.sha256(canonical_bytes).hexdigest()
    sys.stdout.write(json.dumps(payload, indent=2, sort_keys=True) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
