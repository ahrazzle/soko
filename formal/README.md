# Formal Proofs and C11 Parity Harness (`Packed24` and Flow-Cut Conservation)

This directory carries stock pure-`Init` Lean `4.36.0` proofs (`0` external packages, `200/200` theorems reporting literal `[]` axioms under `#print axioms` and `leanchecker --fresh`) alongside an exact-`Q` Python verifier and a standalone C11 scalar/AVX2 micro-kernel for the `Packed24` base-3 encoding and flow-cut / collar conservation invariants used in `soko`.

## Contents

- `lean4/Packed24Ternary.lean` (`96` theorems, `[]` axioms): lossless base-3 `pack5`/`unpack5` bijection (`{-1, 0, +1}^5 <-> {0..242}`), fail-closed rejection of reserved bytes `243..255`, exact `4:5` (`-20%`) storage ratio vs 2-bit ternary packing, tail-padded `243`-entry LUT GEMV equivalence (`T_A11`), `int16`/`int32` overflow bounds (`cols <= 16,777,215`), and exact fixed-point reciprocal base-3 multipliers (`21846/7282/2428/810 >> 16`, `T_A12`).
- `lean4/FlowCutConservation.lean` (`104` theorems, `[]` axioms): discrete `s-t` flow-cut weak/strong duality, Picard-Queyranne reverse-residual `sink_minimal` cut inclusion, the 4-placement Lawler shared-predicate hyperedge cross-pair counterexample, monotone potential unreachability, and concrete 4x5 `BedrockConserved` two-sided collar push conservation (`roomIII14Geom`, `T_B4b`).
- `lean4/VerifyAxioms.lean`: explicit `#print axioms` manifest covering all `200` declared theorems (`96` + `104`).
- `lean4/lean-toolchain`, `lean4/lakefile.toml`, `lean4/lake-manifest.json`: zero-dependency Lean `4.36.0` build configuration (`"packages": []`).
- `verify_lean_axioms.py`: isolated temp-directory `lake build` (`0` warnings), 100% theorem-to-manifest coverage check, strict `does not depend on any axioms` gate, `leanchecker --fresh`, and two fail-closed negative controls (`--r5-controls`).
- `verify_packed24_ternary.py`: pure-stdlib exact-`Q` (`fractions.Fraction` + `int`) verifier with `48`-state `roomIII14Geom` BFS, `20` min-cuts (`5` strict Picard-Queyranne separations), Lawler cross-pair evaluation, `9` negative controls, and deterministic golden parity vectors (`--dump-golden`).
- `packed24_lut.c`: standalone C11 scalar + AVX2 (`vpshufb` + `vpmaddubsw`) harness checking the 243-code bijection, reciprocal multipliers, all `13` sentinel rejections, `6` negative controls, fair multi-width benchmarks, and 3-way C11 Scalar == C11 AVX2 == Python golden parity (`--dump-golden`).

## Verification

```bash
# Static Lean pure-Init audit via soko_mcp's built-in auditor
python3 -B -m soko_mcp.lean4_auditor formal/lean4/Packed24Ternary.lean formal/lean4/FlowCutConservation.lean formal/lean4/VerifyAxioms.lean

# Pure-stdlib exact-Q verifier (3x isolated flags)
python3 -I -B formal/verify_packed24_ternary.py --selftest
python3 -I -O -B formal/verify_packed24_ternary.py --selftest
python3 -I -B -W error formal/verify_packed24_ternary.py --selftest

# Lean 4.36.0 build, 200/200 []-axiom check, leanchecker --fresh, and negative controls
# (builds in a temp directory so formal/lean4/.lake is never left in the checkout)
LEAN_NUM_THREADS=2 python3 -I -B formal/verify_lean_axioms.py --r5-controls

# C11 ASan+UBSan scalar & AVX2 verification + 3-way C11 <-> Python golden parity
cc -std=c11 -O3 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=all formal/packed24_lut.c -o /tmp/packed24_scalar
UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 ASAN_OPTIONS=detect_leaks=1:halt_on_error=1:abort_on_error=1 /tmp/packed24_scalar --quick
/tmp/packed24_scalar --dump-golden > /tmp/golden_c_scalar.json
python3 -I -B formal/verify_packed24_ternary.py --dump-golden > /tmp/golden_py.json
python3 -I -B -c "import json, sys; a=json.load(open('/tmp/golden_py.json')); b=json.load(open('/tmp/golden_c_scalar.json')); sys.exit(0 if a == b else 1)"
rm -f /tmp/packed24_scalar /tmp/golden_c_scalar.json /tmp/golden_py.json

# Integrated unittest suite
python3 -I -B tests/test_formal_packed24_flowcut.py -v
```
