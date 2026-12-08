#!/usr/bin/env python3
"""Fail-Closed Lean 4.36.0 Zero-Axiom (`[]`-Only) & Kernel-Replay Verifier.

Pure Python 3 stdlib (zero floats, zero `/`, zero `**`, zero bare `assert`s, zero `shell=True`):
1. Parses every `theorem` declaration across `Packed24Ternary.lean` and `FlowCutConservation.lean`
   after stripping Lean line (`--`) and nested block (`/- ... -/`) comments.
2. Verifies `VerifyAxioms.lean` contains ONLY allowed imports, comments, blank lines, and
   exact `#print axioms <Module>.<Name>` directives covering 100% of declared theorems with
   zero omissions and zero duplicates.
3. Stages an isolated copy of `lean4/` in a temporary directory (so the source directory stays
   free of `.lake/` build artifacts), runs `lake build`, `lake env lean VerifyAxioms.lean`, and
   `lake env leanchecker --fresh` on all 3 modules.
4. Fails closed (non-zero exit code) if:
   - `lake build` fails or emits any warning/error,
   - `lake env lean VerifyAxioms.lean` fails or emits ANY `depends on axioms:` line (including
     `propext`, `Quot.sound`, `Classical.choice`, `sorryAx`, `Lean.ofReduceBool`, etc.),
   - ANY declared theorem fails to match literal `'<Module>.<Name>' does not depend on any axioms`,
   - `leanchecker --fresh` returns non-zero on any module.
5. With `--r5-controls`, also executes two negative controls in isolated temp copies:
   - `R5_AXIOM_PROPEXT_INJECT`: injects a `propext`-using theorem into `Packed24Ternary.lean`
     and `VerifyAxioms.lean` and requires fail-closed `ERR_NONEMPTY_AXIOMS`,
   - `R5_AXIOM_UNCHECKED_THEOREM`: removes one `#print axioms` line from `VerifyAxioms.lean`
     and requires fail-closed `ERR_MISSING_PRINT_AXIOMS`.
"""

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any, Sequence

TARGET_MODULES: tuple[str, ...] = ("Packed24Ternary", "FlowCutConservation")
ALLOWED_IMPORTS: frozenset[str] = frozenset(TARGET_MODULES)
ZERO_AXIOM_LINE_RE = re.compile(
    r"^'([A-Za-z0-9_]+)\.([A-Za-z0-9_']+)' does not depend on any axioms$"
)
PRINT_AXIOMS_RE = re.compile(r"^#print\s+axioms\s+([A-Za-z0-9_]+)\.([A-Za-z0-9_']+)$")
IMPORT_LINE_RE = re.compile(r"^import\s+([A-Za-z0-9_]+)$")
THEOREM_DECL_RE = re.compile(r"(?:^|\n)[ \t]*(?:(?:private|protected)\s+)?theorem\s+([A-Za-z0-9_']+)")


class LeanAxiomVerificationError(Exception):
    """Fail-closed exception carrying a machine-readable error code."""

    def __init__(self, code: str, detail: str) -> None:
        super().__init__(f"{code}: {detail}")
        self.code = code
        self.detail = detail


def require_ok(cond: bool, code: str, detail: str) -> None:
    if type(cond) is not bool or not cond:
        raise LeanAxiomVerificationError(code, detail)


def strip_lean_comments(src: str) -> str:
    """Strip Lean `--` line comments and nested `/- ... -/` block comments preserving newlines."""
    out: list[str] = []
    i = 0
    n = len(src)
    block_depth = 0
    in_string = False
    while i < n:
        ch = src[i]
        nxt = src[i + 1] if i + 1 < n else ""
        if block_depth > 0:
            if ch == "/" and nxt == "-":
                block_depth += 1
                out.append("  ")
                i += 2
            elif ch == "-" and nxt == "/":
                block_depth -= 1
                out.append("  ")
                i += 2
            elif ch == "\n":
                out.append("\n")
                i += 1
            else:
                out.append(" ")
                i += 1
        elif in_string:
            if ch == "\\" and i + 1 < n:
                out.append("  ")
                i += 2
            elif ch == '"':
                in_string = False
                out.append(" ")
                i += 1
            elif ch == "\n":
                out.append("\n")
                i += 1
            else:
                out.append(" ")
                i += 1
        else:
            if ch == "/" and nxt == "-":
                block_depth = 1
                out.append("  ")
                i += 2
            elif ch == "-" and nxt == "-":
                while i < n and src[i] != "\n":
                    out.append(" ")
                    i += 1
            elif ch == '"':
                in_string = True
                out.append(" ")
                i += 1
            else:
                out.append(ch)
                i += 1
    require_ok(block_depth == 0, "ERR_UNTERMINATED_COMMENT", "unterminated Lean block comment")
    return "".join(out)


def extract_declared_theorems(lean_dir: Path) -> dict[str, list[str]]:
    declared: dict[str, list[str]] = {}
    for mod in TARGET_MODULES:
        mod_path = lean_dir.joinpath(f"{mod}.lean")
        require_ok(mod_path.is_file(), "ERR_MISSING_LEAN_FILE", mod_path.name)
        cleaned = strip_lean_comments(mod_path.read_text(encoding="utf-8"))
        names = THEOREM_DECL_RE.findall(cleaned)
        require_ok(len(names) > 0, "ERR_EMPTY_MODULE_THEOREMS", mod)
        require_ok(len(names) == len(set(names)), "ERR_DUPLICATE_THEOREM_NAME", mod)
        declared[mod] = names
    return declared


def parse_verify_axioms_manifest(lean_dir: Path) -> list[str]:
    va_path = lean_dir.joinpath("VerifyAxioms.lean")
    require_ok(va_path.is_file(), "ERR_MISSING_VERIFY_AXIOMS", "VerifyAxioms.lean absent")
    cleaned = strip_lean_comments(va_path.read_text(encoding="utf-8"))
    printed: list[str] = []
    seen: set[str] = set()
    imported: set[str] = set()
    for lineno, raw_line in enumerate(cleaned.splitlines(), start=1):
        line = raw_line.strip()
        if not line:
            continue
        m_imp = IMPORT_LINE_RE.match(line)
        if m_imp is not None:
            mod = m_imp.group(1)
            require_ok(mod in ALLOWED_IMPORTS, "ERR_DISALLOWED_IMPORT", f"line {lineno}: {mod}")
            imported.add(mod)
            continue
        m_ax = PRINT_AXIOMS_RE.match(line)
        require_ok(
            m_ax is not None,
            "ERR_DISALLOWED_VERIFY_AXIOMS_LINE",
            f"line {lineno}: {line}",
        )
        assert_mod = m_ax.group(1)
        assert_name = m_ax.group(2)
        require_ok(assert_mod in ALLOWED_IMPORTS, "ERR_DISALLOWED_MODULE", assert_mod)
        fq = f"{assert_mod}.{assert_name}"
        require_ok(fq not in seen, "ERR_DUPLICATE_PRINT_AXIOMS", fq)
        seen.add(fq)
        printed.append(fq)
    require_ok(imported == ALLOWED_IMPORTS, "ERR_INCOMPLETE_IMPORTS", f"got {sorted(imported)}")
    return printed


def stage_clean_lean_copy(lean_dir: Path, dst_dir: Path) -> None:
    required_files = (
        "lean-toolchain",
        "lakefile.toml",
        "lake-manifest.json",
        "Packed24Ternary.lean",
        "FlowCutConservation.lean",
        "VerifyAxioms.lean",
    )
    for rel in required_files:
        src = lean_dir.joinpath(rel)
        require_ok(src.is_file(), "ERR_MISSING_LEAN_PROJECT_FILE", rel)
        shutil.copy2(src, dst_dir.joinpath(rel))


def verify_lean_project_axioms(
    lean_dir: Path,
    run_leanchecker: bool = True,
) -> dict[str, Any]:
    """Fail-closed build, 100% []-axiom check, and optional leanchecker --fresh replay."""
    declared_map = extract_declared_theorems(lean_dir)
    declared_list = [f"{m}.{t}" for m in TARGET_MODULES for t in declared_map[m]]
    declared_set = set(declared_list)
    printed_list = parse_verify_axioms_manifest(lean_dir)
    printed_set = set(printed_list)

    missing = sorted(declared_set - printed_set)
    extra = sorted(printed_set - declared_set)
    require_ok(
        len(missing) == 0,
        "ERR_MISSING_PRINT_AXIOMS",
        f"missing {len(missing)} theorems (first: {missing[0] if missing else ''})",
    )
    require_ok(
        len(extra) == 0,
        "ERR_EXTRA_PRINT_AXIOMS",
        f"extra {len(extra)} entries (first: {extra[0] if extra else ''})",
    )

    src_hash = hashlib.sha256()
    for rel in (
        "lean-toolchain",
        "lakefile.toml",
        "lake-manifest.json",
        "Packed24Ternary.lean",
        "FlowCutConservation.lean",
        "VerifyAxioms.lean",
    ):
        src_hash.update(rel.encode("utf-8"))
        src_hash.update(b"\0")
        src_hash.update(lean_dir.joinpath(rel).read_bytes())

    with tempfile.TemporaryDirectory(prefix="soko_ax_check_") as tmp_name:
        work_dir = Path(tmp_name)
        stage_clean_lean_copy(lean_dir, work_dir)

        build_env = dict(os.environ)
        build_env.setdefault("LEAN_NUM_THREADS", "2")
        build_proc = subprocess.run(
            ["lake", "build"],
            cwd=work_dir,
            env=build_env,
            capture_output=True,
            text=True,
            check=False,
        )
        require_ok(
            build_proc.returncode == 0,
            "ERR_LAKE_BUILD_FAILED",
            f"rc={build_proc.returncode}: {(build_proc.stderr or build_proc.stdout).strip()[:300]}",
        )
        combined_build = f"{build_proc.stdout}\n{build_proc.stderr}"
        require_ok(
            "warning:" not in combined_build and "error:" not in combined_build,
            "ERR_LAKE_BUILD_WARNINGS",
            combined_build.strip()[:300],
        )

        ax_proc = subprocess.run(
            ["lake", "env", "lean", "VerifyAxioms.lean"],
            cwd=work_dir,
            capture_output=True,
            text=True,
            check=False,
        )
        require_ok(
            ax_proc.returncode == 0,
            "ERR_LEAN_AXIOMS_EXEC_FAILED",
            f"rc={ax_proc.returncode}: {ax_proc.stderr.strip()[:300]}",
        )
        require_ok(
            ax_proc.stderr.strip() == "",
            "ERR_LEAN_AXIOMS_STDERR",
            ax_proc.stderr.strip()[:300],
        )

        verified_set: set[str] = set()
        for raw_line in ax_proc.stdout.splitlines():
            line = raw_line.strip()
            if not line:
                continue
            if "depends on axioms:" in line:
                raise LeanAxiomVerificationError("ERR_NONEMPTY_AXIOMS", line)
            m_ok = ZERO_AXIOM_LINE_RE.match(line)
            require_ok(m_ok is not None, "ERR_UNEXPECTED_AXIOM_LINE", line)
            fq = f"{m_ok.group(1)}.{m_ok.group(2)}"
            require_ok(fq not in verified_set, "ERR_DUPLICATE_AXIOM_OUTPUT", fq)
            verified_set.add(fq)

        require_ok(
            verified_set == declared_set,
            "ERR_AXIOM_COVERAGE_MISMATCH",
            f"verified={len(verified_set)} declared={len(declared_set)}",
        )

        leanchecker_modules: list[str] = []
        if run_leanchecker:
            for mod in ("Packed24Ternary", "FlowCutConservation", "VerifyAxioms"):
                lc_proc = subprocess.run(
                    ["lake", "env", "leanchecker", mod],
                    cwd=work_dir,
                    capture_output=True,
                    text=True,
                    check=False,
                )
                require_ok(
                    lc_proc.returncode == 0,
                    "ERR_LEANCHECKER_FAILED",
                    f"{mod} rc={lc_proc.returncode}: {lc_proc.stderr.strip()[:200]}",
                )
                leanchecker_modules.append(mod)
            lc_fresh = subprocess.run(
                ["lake", "env", "leanchecker", "--fresh", "VerifyAxioms"],
                cwd=work_dir,
                capture_output=True,
                text=True,
                check=False,
            )
            require_ok(
                lc_fresh.returncode == 0,
                "ERR_LEANCHECKER_FRESH_FAILED",
                f"VerifyAxioms --fresh rc={lc_fresh.returncode}: {lc_fresh.stderr.strip()[:200]}",
            )
            leanchecker_modules.append("VerifyAxioms --fresh")

    return {
        "modules": {m: len(declared_map[m]) for m in TARGET_MODULES},
        "declared_theorems": len(declared_set),
        "verified_zero_axiom_theorems": len(verified_set),
        "nonempty_axiom_theorems": 0,
        "leanchecker_fresh_modules": leanchecker_modules,
        "lean_sources_sha256": src_hash.hexdigest(),
    }


def run_r5_axiom_negative_controls(lean_dir: Path) -> list[dict[str, str]]:
    """Verify the axiom gate FAILS CLOSED on injected `propext` and omitted `#print axioms`."""
    controls: list[dict[str, str]] = []

    # R5_A1: Inject a theorem depending on `propext` -> MUST fail with ERR_NONEMPTY_AXIOMS
    with tempfile.TemporaryDirectory(prefix="soko_ax_r5_propext_") as tmp_name:
        mut_dir = Path(tmp_name)
        stage_clean_lean_copy(lean_dir, mut_dir)
        p24_path = mut_dir.joinpath("Packed24Ternary.lean")
        va_path = mut_dir.joinpath("VerifyAxioms.lean")
        p24_src = p24_path.read_text(encoding="utf-8")
        injected = (
            "\ntheorem r5_propext_probe (P : Prop) : (P ↔ P) → P = P := fun h => propext h\n"
            "\nend Packed24Ternary\n"
        )
        require_ok(p24_src.rstrip().endswith("end Packed24Ternary"), "ERR_R5_SETUP", "missing end")
        p24_path.write_text(
            p24_src.rstrip()[: -len("end Packed24Ternary")] + injected,
            encoding="utf-8",
        )
        va_path.write_text(
            va_path.read_text(encoding="utf-8") + "#print axioms Packed24Ternary.r5_propext_probe\n",
            encoding="utf-8",
        )
        caught: str | None = None
        try:
            verify_lean_project_axioms(mut_dir, run_leanchecker=False)
        except LeanAxiomVerificationError as exc:
            caught = exc.code
        require_ok(
            caught == "ERR_NONEMPTY_AXIOMS",
            "ERR_R5_PROPEXT_ESCAPED",
            f"expected ERR_NONEMPTY_AXIOMS, got {caught}",
        )
        controls.append({"control_id": "R5_AX_01_PROPEXT_INJECTION", "caught_code": "ERR_NONEMPTY_AXIOMS"})

    # R5_A2: Drop one `#print axioms` line -> MUST fail with ERR_MISSING_PRINT_AXIOMS
    with tempfile.TemporaryDirectory(prefix="soko_ax_r5_omit_") as tmp_name:
        mut_dir = Path(tmp_name)
        stage_clean_lean_copy(lean_dir, mut_dir)
        va_path = mut_dir.joinpath("VerifyAxioms.lean")
        lines = va_path.read_text(encoding="utf-8").splitlines()
        dropped = [ln for ln in lines if ln.strip() != "#print axioms Packed24Ternary.T_A11_lut_gemv_exact_equivalence"]
        require_ok(len(dropped) == len(lines) - 1, "ERR_R5_SETUP", "failed to drop T_A11 line")
        va_path.write_text("\n".join(dropped) + "\n", encoding="utf-8")
        caught = None
        try:
            verify_lean_project_axioms(mut_dir, run_leanchecker=False)
        except LeanAxiomVerificationError as exc:
            caught = exc.code
        require_ok(
            caught == "ERR_MISSING_PRINT_AXIOMS",
            "ERR_R5_OMISSION_ESCAPED",
            f"expected ERR_MISSING_PRINT_AXIOMS, got {caught}",
        )
        controls.append({"control_id": "R5_AX_02_OMITTED_THEOREM", "caught_code": "ERR_MISSING_PRINT_AXIOMS"})

    return controls


def verify_self_ast_purity(source_path: Path) -> None:
    tree = ast.parse(source_path.read_text(encoding="utf-8"), filename=source_path.name)
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and isinstance(node.value, (float, complex)):
            raise LeanAxiomVerificationError("ERR_AST_FLOAT_LITERAL", f"line {node.lineno}")
        if isinstance(node, ast.Div):
            raise LeanAxiomVerificationError("ERR_AST_FLOAT_DIV", f"line {node.lineno}")
        if isinstance(node, ast.Pow):
            raise LeanAxiomVerificationError("ERR_AST_POW_OP", f"line {node.lineno}")
        if isinstance(node, ast.Assert):
            raise LeanAxiomVerificationError("ERR_AST_BARE_ASSERT", f"line {node.lineno}")


def main(argv: Sequence[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    lean_dir = Path(__file__).resolve().parent.joinpath("lean4")
    run_r5 = False
    run_lc = True
    i = 0
    while i < len(args):
        arg = args[i]
        if arg == "--r5-controls":
            run_r5 = True
            i += 1
        elif arg == "--no-leanchecker":
            run_lc = False
            i += 1
        elif arg == "--lean-dir" and i + 1 < len(args):
            lean_dir = Path(args[i + 1]).resolve()
            i += 2
        else:
            sys.stderr.write(f"FATAL [ERR_CLI_ARG]: unsupported flag {arg}\n")
            return 2

    try:
        verify_self_ast_purity(Path(__file__).resolve())
        result = verify_lean_project_axioms(lean_dir, run_leanchecker=run_lc)
        r5_controls: list[dict[str, str]] = []
        if run_r5:
            r5_controls = run_r5_axiom_negative_controls(lean_dir)
    except LeanAxiomVerificationError as exc:
        sys.stderr.write(f"FATAL [{exc.code}]: {exc.detail}\n")
        return 2

    payload = {
        "schema": "soko.formal.lean4_zero_axiom_gate.v1",
        "status": "PASS",
        "lean_axiom_audit": result,
        "r5_controls_count": len(r5_controls),
        "r5_controls": r5_controls,
    }
    canon = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    payload["payload_sha256"] = hashlib.sha256(canon).hexdigest()
    sys.stdout.write(json.dumps(payload, indent=2, sort_keys=True) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
