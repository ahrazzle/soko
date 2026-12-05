"""Regression tests for cold_start_macro.plan and mcproof receipts_analysis."""
import ast
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from experiments.cold_start_macro import plan


class TestColdStartPlan(unittest.TestCase):
    """Ensure plan.py documents only supported directives and fails closed."""

    def test_docstring_omits_unsupported_tilde(self):
        self.assertNotIn("P~F", plan.__doc__ or "")

    def test_valid_colon_and_arrow_directives(self):
        p = plan.Plan().run("# comment\nF: R\nF>2,1\n")
        self.assertEqual(p.active(), ("F", (2, 1)))
        self.assertEqual(p.route, "RL")
        self.assertEqual(p.log, [("F: R", "R"), ("F>2,1", "L")])

    def test_rejects_unsupported_directives(self):
        for bad in ("P~F", "F?1", "F", "Z: R"):
            with self.subTest(directive=bad):
                p = plan.Plan()
                with self.assertRaises(ValueError):
                    p.run(bad)
                self.assertEqual(p.route, "")
                self.assertEqual(p.log, [])


class TestReceiptsAnalysisPy310Compat(unittest.TestCase):
    """Ensure receipts_analysis.py stays compatible with Python >=3.10."""

    SCRIPT = ROOT / "evidence" / "2026-11-20-mcproof-holdout-cap" / "receipts_analysis.py"

    def test_no_pep701_fstring_syntax(self):
        src = self.SCRIPT.read_text(encoding="utf-8")
        tree = ast.parse(src, filename=str(self.SCRIPT))
        for node in ast.walk(tree):
            if not isinstance(node, ast.JoinedStr):
                continue
            seg = ast.get_source_segment(src, node) or ""
            inner = [n for n in ast.walk(node) if n is not node and isinstance(n, ast.JoinedStr)]
            self.assertEqual(inner, [], f"nested f-string at line {node.lineno}: {seg!r}")
            outer_quote = seg.lstrip("fFrRuU")[:1]
            for val in node.values:
                if isinstance(val, ast.FormattedValue):
                    expr_seg = ast.get_source_segment(src, val) or ""
                    self.assertNotIn("\\", expr_seg, f"backslash in f-string expr at line {node.lineno}")
                    if outer_quote:
                        self.assertNotIn(
                            outer_quote,
                            expr_seg,
                            f"outer quote {outer_quote!r} reused inside f-string expr at line {node.lineno}",
                        )

    def test_receipts_analysis_executes_cleanly(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ver = root / "verification"
            ev = root / "compile" / "artifacts" / "evaluation"
            ver.mkdir(parents=True)
            ev.mkdir(parents=True)
            (ver / "vault_arm_b0.json").write_text(
                json.dumps(
                    {
                        "decoding": {"seed": 42},
                        "private_holdout": {
                            "total_passed": 0,
                            "total_count": 2,
                            "items": [{"id": "HOLD-B-01", "error_categories": ["syntax_error"]}],
                        },
                    }
                ),
                encoding="utf-8",
            )
            (ver / "vault_arm_b1.json").write_text(
                json.dumps(
                    {
                        "private_holdout": {
                            "total_passed": 1,
                            "total_count": 2,
                            "items": [{"id": "HOLD-B-01", "error_categories": ["syntax_error"]}],
                        }
                    }
                ),
                encoding="utf-8",
            )
            (ver / "vault_arms_adapters.json").write_text(
                json.dumps(
                    {
                        "arms": {
                            "P2-B": {
                                "private_holdout": {
                                    "total_passed": 2,
                                    "total_count": 2,
                                    "items": [
                                        {
                                            "id": "HOLD-B-01",
                                            "error_categories": ["syntax_error"],
                                            "family": "B",
                                            "elapsed_ms": 1000,
                                        }
                                    ],
                                },
                                "general_retention": {
                                    "items": [{"domain": "math", "elapsed_ms": 500}],
                                },
                            }
                        }
                    }
                ),
                encoding="utf-8",
            )
            (ver / "score_arms_against_vault.py").write_text(
                "query_split(base_url, holdout_rows, max_tokens=512)\n",
                encoding="utf-8",
            )
            (ev / "validation_scorecard.json").write_text(
                json.dumps({"decoding": {"max_tokens": 1024}, "arms": {"B0": {"by_family": {"B": {"passed": 1}}}}}),
                encoding="utf-8",
            )
            res = subprocess.run(
                [sys.executable, "-I", "-B", str(self.SCRIPT), td],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            first_line = res.stdout.splitlines()[0]
            self.assertEqual(first_line, "arms: 3; passes: B0 0/2, B1 1/2, P2-B 2/2")


if __name__ == "__main__":
    unittest.main()
