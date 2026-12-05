"""Regression tests for Apache-2.0 license presence, zero bare asserts in production modules,
fail-closed Part II baseline check under python -O, and missing-numpy guards in mde_soko.
"""

from __future__ import annotations

import ast
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

import mde_soko.compiler as mde_compiler  # noqa: E402
import mde_soko.harvester as mde_harvester  # noqa: E402
from mde_soko.lineage import verify_soko_lineage  # noqa: E402
from soko_mcp.checker_auditor import audit_builtin_soko_oracles  # noqa: E402
from soko_mcp.integrity import verify_source_manifest  # noqa: E402
import soko_mcp.oracle as soko_oracle  # noqa: E402


class HygieneGuardsLicenseTests(unittest.TestCase):
    def test_apache2_license_present_and_matches_pyproject(self) -> None:
        lic_path = REPO_ROOT / "LICENSE"
        self.assertTrue(lic_path.is_file(), "Root LICENSE file must exist")
        raw = lic_path.read_bytes()
        self.assertNotIn(b"\r", raw, "LICENSE must use LF line endings only")
        text = raw.decode("utf-8")
        self.assertIn("Apache License", text)
        self.assertIn("Version 2.0, January 2004", text)
        self.assertIn("http://www.apache.org/licenses/", text)
        pyproject = (REPO_ROOT / "pyproject.toml").read_text(encoding="utf-8")
        self.assertIn('license = {text = "Apache-2.0"}', pyproject)

    def test_zero_bare_asserts_in_production_modules(self) -> None:
        offenders: list[str] = []
        for rel_dir in ("soko_mcp", "mde_soko", "tracks", "tools"):
            base = REPO_ROOT / rel_dir
            if not base.is_dir():
                continue
            for py_file in sorted(base.rglob("*.py")):
                tree = ast.parse(py_file.read_text(encoding="utf-8"), filename=str(py_file))
                for node in ast.walk(tree):
                    if isinstance(node, ast.Assert):
                        rel = py_file.relative_to(REPO_ROOT).as_posix()
                        offenders.append(f"{rel}:{node.lineno}")
        self.assertEqual(offenders, [], f"Production modules must not use bare assert: {offenders}")

    def test_oracle_planted_bug_audit_fails_closed_under_optimize(self) -> None:
        clean = soko_oracle.run_planted_bug_audit()
        self.assertEqual(clean["epistemic_status"], "VERIFIED")
        self.assertEqual(clean["planted_bugs_caught"], 10)
        self.assertTrue(clean["all_caught"])

        orig_step = soko_oracle.PuzzleScriptOracle.step
        p2_grid = ["#######", "#R..OG#", "#..4FG#", "#######"]

        def sabotaged_step(self_oracle: soko_oracle.PuzzleScriptOracle, key: str) -> tuple[bool, bool]:
            res = orig_step(self_oracle, key)
            if (
                self_oracle.part == 2
                and self_oracle.h == len(p2_grid)
                and self_oracle.w == len(p2_grid[0])
                and self_oracle.flags.bug_id is None
                and key == "D"
            ):
                self_oracle.obj[1][4] = "."
            return res

        with patch.object(soko_oracle.PuzzleScriptOracle, "step", sabotaged_step):
            failed = soko_oracle.run_planted_bug_audit()

        self.assertEqual(failed["epistemic_status"], "FAILED_BASELINE")
        self.assertEqual(failed["failed_vector"], "PART_II_BLOCKED_CANCEL_DRAGON")
        self.assertEqual(failed["detail"]["expected_cell_1_4"], "O")
        self.assertEqual(failed["detail"]["actual_cell_1_4"], ".")

    def test_compiler_and_harvester_numpy_guards_raise_import_error(self) -> None:
        dummy_npz = REPO_ROOT / "mde_soko" / "artifacts" / "harvested_soko_activations.npz"
        p2b_dir = REPO_ROOT / "mde_soko" / "artifacts" / "p2b"

        with patch.object(mde_compiler, "np", None):
            with self.assertRaises(ModuleNotFoundError) as ctx_unpack:
                mde_compiler._unpack_activations_npz(dummy_npz)
            self.assertIn("numpy", str(ctx_unpack.exception).lower())
            self.assertIsInstance(ctx_unpack.exception, ImportError)

            with tempfile.TemporaryDirectory(prefix="soko_np_guard_") as td:
                with self.assertRaises(ModuleNotFoundError) as ctx_comp:
                    mde_compiler.compile_soko_p2b_from_npz(
                        activations_npz=dummy_npz,
                        output_dir=Path(td) / "out",
                        base_weights_sha256="0" * 64,
                        repo_root=REPO_ROOT,
                    )
                self.assertIn("numpy", str(ctx_comp.exception).lower())
                self.assertFalse((Path(td) / "out").exists(), "Must fail before creating output_dir")

                with self.assertRaises(ModuleNotFoundError) as ctx_rederive:
                    mde_compiler.verify_zero_byte_rederivation(
                        expected_dir=p2b_dir,
                        rederive_dir=Path(td) / "rederive",
                        activations_npz=dummy_npz,
                        repo_root=REPO_ROOT,
                    )
                self.assertIn("numpy", str(ctx_rederive.exception).lower())

            for fn, args, kwargs in (
                (mde_compiler.quantize_f16_exact, ([[1.0]],), {}),
                (mde_compiler.quantize_sym_per_channel, ([[1.0]],), {"bits": 8, "axis": 0}),
                (
                    mde_compiler.build_fixed_radix_certificate,
                    ([[1.0]], [[1.0]], [[1.0]]),
                    {"factor_digest": "0" * 64, "quant_dtype": "f16"},
                ),
                (mde_compiler.decompose_rank_r_canonical, ([[1.0]], [[1.0]], 1), {}),
                (
                    mde_compiler.solve_betaedit_float64,
                    (),
                    {
                        "k0_noise_scaled": [[1.0]],
                        "k0_anchors": [[1.0]],
                        "compile_keys": [[1.0]],
                        "compile_residuals": [[1.0]],
                    },
                ),
                (
                    mde_compiler.solve_p2a_unprojected_float64,
                    (),
                    {
                        "compile_keys": [[1.0]],
                        "compile_residuals": [[1.0]],
                        "target_frobenius": 1.0,
                    },
                ),
                (
                    mde_compiler.write_gguf_v3_lora,
                    (Path("/nonexistent.gguf"),),
                    {
                        "architecture": "qwen35",
                        "lora_alpha": 8.0,
                        "target_tensor": "t",
                        "factor_b": [[1.0]],
                        "factor_a": [[1.0]],
                    },
                ),
            ):
                with self.assertRaises(ModuleNotFoundError, msg=f"{fn.__name__} must guard missing numpy"):
                    fn(*args, **kwargs)

            # Pure-stdlib verification APIs must keep working when numpy is absent.
            cert_raw = (p2b_dir / "soko-eval.p2b.certificate.json").read_text(encoding="utf-8")
            cert = mde_compiler.load_strict_certificate_json(cert_raw)
            ok_cert, probs_cert = cert.verify_division_free(mde_compiler.PRE_REGISTERED_GATE_POLICY)
            self.assertTrue(ok_cert, f"Stdlib certificate check failed without numpy: {probs_cert}")

            binding = json.loads((p2b_dir / "soko-eval.p2b.binding.json").read_text(encoding="utf-8"))
            ok_slab, probs_slab = mde_compiler.verify_wfsl_slab(
                p2b_dir / "soko-eval.p2b.f16.wfsl",
                gate_policy=mde_compiler.PRE_REGISTERED_GATE_POLICY,
                expected_zone_manifest_id=binding["zone_manifest_id"],
                expected_base_weights_sha256=binding["base_weights_sha256"],
            )
            self.assertTrue(ok_slab, f"Stdlib WFSL check failed without numpy: {probs_slab}")

        with patch.object(mde_harvester, "np", None):
            with self.assertRaises(ModuleNotFoundError):
                mde_harvester.exact_up_proj_swiglu_residual_f64(
                    [1.0], [1.0], 1.0, [[1.0]], [1.0], [[1.0]], [0], [0]
                )
            with self.assertRaises(ModuleNotFoundError):
                mde_harvester._canonical_svd_sketch([[1.0]], 1)
            with self.assertRaises(ModuleNotFoundError):
                mde_harvester.harvest_soko_activations(repo_root=REPO_ROOT)

    def test_tcb_integrity_builtin_oracle_lint_and_lineage(self) -> None:
        tcb = verify_source_manifest(REPO_ROOT, REPO_ROOT / "SHA256SUMS")
        self.assertTrue(tcb["source_integrity_verified"], f"SHA256SUMS failed: {tcb}")
        self.assertEqual(tcb["files_verified"], 21)

        lint = audit_builtin_soko_oracles()
        self.assertEqual(lint["epistemic_status"], "LINT_PASS")
        self.assertEqual(lint["verdict"], "PASS")
        self.assertTrue(lint["distinct_alpha_skeleton"])
        self.assertEqual(lint["spec_audit"]["findings_count"], 0)
        self.assertEqual(lint["impl_audit"]["findings_count"], 0)

        lin = verify_soko_lineage(repo_root=REPO_ROOT)
        self.assertTrue(lin["ok"], f"mde_soko lineage failed: {lin}")


if __name__ == "__main__":
    unittest.main()
