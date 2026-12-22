import contextlib
import io
import json
import unittest
from unittest.mock import patch

import vulnerabilities as v


def result(version, cves):
    return json.dumps([{
        "name": f"example-{version}", "pname": "example", "affected_by": list(cves),
        "cvssv3_basescore": {k: score for k, score in cves.items() if score is not None},
    }])


class VulnerabilityCheck(unittest.TestCase):
    def test_findings_and_comparison(self):
        old = v.parse(result(1, {"CVE-2025-1234": 7.8}), 2)
        new = v.parse(result(2, {"CVE-2025-1234": 7.8, "CVE-2025-5678": 9,
                                 "CVE-2025-12345": None}), 2)
        with contextlib.redirect_stdout(io.StringIO()) as text:
            v.report(new, old)
        report = text.getvalue()
        self.assertIn("[NEW] example-2  CVE-2025-5678  CVSS v3 9.0 CRITICAL", report)
        self.assertIn("CVSS v3 7.8 High", report)
        self.assertIn("CVSS v3 unavailable", report)
        self.assertIn("New package/CVE pairs: 2", report)
        self.assertIn("Vulnerable packages: 1", report)
        self.assertIn("Critical CVEs: 1", report)

    def test_no_false_success(self):
        self.assertEqual(v.parse("[]", 0), {})
        finding = result(1, {"CVE-2025-1234": 7})
        for status, data in ((0, finding), (1, "[]"), (2, ""), (2, "[]"), (2, "{}"),
                             (2, result(1, {})), (2, result(1, {"CVE-2025-1234": 11}))):
            with self.subTest(status=status, data=data), self.assertRaises(ValueError):
                v.parse(data, status)

    def test_reports_missing_package_metadata(self):
        log = """DEBUG:vulnix.nix:qpi_deriver: /nix/store/test.drv
DEBUG:vulnix.derivation:Loading drv test
DEBUG:vulnix.nix:qpi_deriver: None
DEBUG:vulnix.nix:Skipping closure path without deriver: input
"""
        with contextlib.redirect_stdout(io.StringIO()) as text:
            v.coverage(log)
        self.assertIn("1 raw inputs", text.getvalue())
        for bad in ("", log.replace("None", "/nix/store/missing.drv"), log + "ERROR:bad"):
            with self.assertRaises(ValueError):
                v.coverage(bad)

    @patch.object(v.subprocess, "run")
    def test_system_queries_runtime_closure_and_propagates_failure(self, run):
        run.return_value.returncode = 2
        run.return_value.stderr = "cannot load NVD"
        run.return_value.stdout = ""
        with patch.object(v.Path, "resolve"), self.assertRaisesRegex(ValueError, "cannot load NVD"):
            v.main([])
        self.assertIn("--closure", run.call_args.args[0])
        self.assertIn("--system", run.call_args.args[0])


if __name__ == "__main__":
    unittest.main()
