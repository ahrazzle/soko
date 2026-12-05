"""Integration tests for formal/ Lean 4.36.0 proofs, exact-Q verifier, and C11 golden parity."""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

REPO_ROOT = Path(__file__).resolve().parent.parent
FORMAL_DIR = REPO_ROOT / "formal"
LEAN_DIR = FORMAL_DIR / "lean4"
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))
if str(FORMAL_DIR) not in sys.path:
    sys.path.insert(0, str(FORMAL_DIR))

from soko_mcp.integrity import verify_source_manifest  # noqa: E402
from soko_mcp.lean4_auditor import audit_lean4_source  # noqa: E402
import verify_lean_axioms  # noqa: E402
import verify_packed24_ternary  # noqa: E402


def _find_c_compiler() -> str | None:
    for cand in ("cc", "gcc", "clang"):
        found = shutil.which(cand)
        if found:
            return found
    return None


class FormalPacked24FlowCutTests(unittest.TestCase):
    def test_lean4_sources_pass_builtin_pure_init_auditor_and_manifest_coverage(self) -> None:
        self.assertFalse(
            (LEAN_DIR / ".lake").exists(),
            "formal/lean4/.lake must not exist in the repository working tree",
        )
        manifest = json.loads((LEAN_DIR / "lake-manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest.get("packages"), [], "Lean manifest must have zero external packages")
        self.assertEqual(
            (LEAN_DIR / "lean-toolchain").read_text(encoding="utf-8").strip(),
            "leanprover/lean4:v4.36.0",
        )

        for fname in ("Packed24Ternary.lean", "FlowCutConservation.lean", "VerifyAxioms.lean"):
            src = (LEAN_DIR / fname).read_text(encoding="utf-8")
            res = audit_lean4_source(src, label=fname)
            self.assertTrue(res["ok"], f"soko_mcp.lean4_auditor failed on {fname}: {res}")
            self.assertEqual(res["finding_count"], 0, f"Unexpected findings in {fname}: {res}")

        verify_lean_axioms.verify_self_ast_purity(FORMAL_DIR / "verify_lean_axioms.py")
        declared = verify_lean_axioms.extract_declared_theorems(LEAN_DIR)
        self.assertEqual(len(declared["Packed24Ternary"]), 96)
        self.assertEqual(len(declared["FlowCutConservation"]), 104)

        printed = verify_lean_axioms.parse_verify_axioms_manifest(LEAN_DIR)
        expected = [f"{mod}.{name}" for mod in ("Packed24Ternary", "FlowCutConservation") for name in declared[mod]]
        self.assertEqual(set(printed), set(expected))
        self.assertEqual(len(printed), 200)

    def test_exact_q_verifier_selftest_and_golden_digest(self) -> None:
        proc = subprocess.run(
            [sys.executable, "-I", "-B", str(FORMAL_DIR / "verify_packed24_ternary.py"), "--selftest"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, f"verify_packed24_ternary failed: {proc.stderr}")
        self.assertEqual(proc.stderr, "")
        payload = json.loads(proc.stdout)
        self.assertEqual(payload["status"], "PASS")
        self.assertEqual(payload["r5_negative_controls_count"], 9)
        self.assertEqual(
            payload["golden_parity"]["golden_parity_sha256"],
            "c0afe5277ce2400fda190b880c0ead644ae035a1be954e8ac07bf24b6f6ab616",
        )
        self.assertTrue(payload["flow_cut_and_conservation"]["conservation_deficit10_unreachable"])

    @unittest.skipUnless(_find_c_compiler() is not None, "C11 compiler required for packed24_lut.c parity test")
    def test_c11_packed24_quick_and_golden_parity_matches_python(self) -> None:
        cc = _find_c_compiler()
        self.assertIsNotNone(cc)
        py_golden = verify_packed24_ternary.build_golden_parity_payload()
        py_canon = json.dumps(py_golden, sort_keys=True, separators=(",", ":"))

        with tempfile.TemporaryDirectory(prefix="soko_p24_c11_") as td:
            bin_path = Path(td) / "packed24_lut"
            comp = subprocess.run(
                [
                    str(cc),
                    "-std=c11",
                    "-O2",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    str(FORMAL_DIR / "packed24_lut.c"),
                    "-o",
                    str(bin_path),
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(comp.returncode, 0, f"C11 compile failed: {comp.stderr}")

            quick = subprocess.run([str(bin_path), "--quick"], capture_output=True, text=True, check=False)
            self.assertEqual(quick.returncode, 0, f"packed24_lut --quick failed: {quick.stderr}")
            self.assertEqual(quick.stderr, "")
            quick_doc = json.loads(quick.stdout)
            self.assertEqual(quick_doc["status"], "PASS")
            self.assertEqual(
                quick_doc["golden_parity_sha256"],
                py_golden["golden_parity_sha256"],
            )

            c_dump = subprocess.run([str(bin_path), "--dump-golden"], capture_output=True, text=True, check=False)
            self.assertEqual(c_dump.returncode, 0, f"packed24_lut --dump-golden failed: {c_dump.stderr}")
            self.assertEqual(c_dump.stderr, "")
            c_golden = json.loads(c_dump.stdout)
            c_canon = json.dumps(c_golden, sort_keys=True, separators=(",", ":"))
            self.assertEqual(c_golden, py_golden)
            self.assertEqual(c_canon, py_canon)
            self.assertEqual(
                hashlib.sha256(c_canon.encode("utf-8")).hexdigest(),
                hashlib.sha256(py_canon.encode("utf-8")).hexdigest(),
            )

    @unittest.skipUnless(shutil.which("lake") is not None, "Lean 4 / lake required for live kernel replay")
    def test_lean4_live_zero_axioms_and_leanchecker_fresh(self) -> None:
        env = dict(os.environ)
        env.setdefault("LEAN_NUM_THREADS", "2")
        proc = subprocess.run(
            [sys.executable, "-I", "-B", str(FORMAL_DIR / "verify_lean_axioms.py")],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, f"verify_lean_axioms failed: {proc.stderr}")
        self.assertEqual(proc.stderr, "")
        doc = json.loads(proc.stdout)
        self.assertEqual(doc["status"], "PASS")
        ax = doc["lean_axiom_audit"]
        self.assertEqual(ax["declared_theorems"], 200)
        self.assertEqual(ax["verified_zero_axiom_theorems"], 200)
        self.assertEqual(ax["nonempty_axiom_theorems"], 0)
        self.assertEqual(
            ax["leanchecker_fresh_modules"],
            ["Packed24Ternary", "FlowCutConservation", "VerifyAxioms", "VerifyAxioms --fresh"],
        )

    def test_root_tcb_manifest_unchanged_and_valid(self) -> None:
        tcb = verify_source_manifest(REPO_ROOT, REPO_ROOT / "SHA256SUMS")
        self.assertTrue(tcb["source_integrity_verified"], f"SHA256SUMS failed: {tcb}")
        self.assertEqual(tcb["files_verified"], 21)


if __name__ == "__main__":
    unittest.main()
