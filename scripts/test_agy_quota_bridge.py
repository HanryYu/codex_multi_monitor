import json
import plistlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from agy_quota_bridge import capture_quota


class QuotaBridgeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.app = Path(self.temp.name) / "CodexMonitor.app"
        (self.app / "Contents").mkdir(parents=True)
        self.raw = json.dumps({"quota": {"3p-5h": {"remaining_fraction": 0.75}}}).encode()

    def write_info(self, supported):
        with (self.app / "Contents/Info.plist").open("wb") as stream:
            plistlib.dump({"CodexMonitorSupportsAgyQuotaCapture": supported}, stream)

    @patch("agy_quota_bridge.subprocess.run")
    def test_old_app_is_never_launched(self, run):
        self.assertFalse(capture_quota(self.raw, self.app))
        self.write_info(False)
        self.assertFalse(capture_quota(self.raw, self.app))
        self.write_info("true")
        self.assertFalse(capture_quota(self.raw, self.app))
        run.assert_not_called()

    @patch("agy_quota_bridge.subprocess.run")
    def test_supported_app_receives_quota_input(self, run):
        self.write_info(True)
        run.return_value.returncode = 0
        self.assertTrue(capture_quota(self.raw, self.app))
        self.assertEqual(run.call_args.args[0][-1], "--capture-agy-quota")
        self.assertEqual(json.loads(run.call_args.kwargs["input"]), json.loads(self.raw))
        self.assertEqual(run.call_args.kwargs["timeout"], 0.8)

    @patch("agy_quota_bridge.subprocess.run")
    def test_unrelated_status_data_is_not_forwarded(self, run):
        self.write_info(True)
        run.return_value.returncode = 0
        state = json.loads(self.raw)
        state.update(email="private@example.com", access_token="private-token", conversation_title="private title")
        state["quota"]["3p-5h"]["access_token"] = "bucket-secret"
        state["model"] = {"id": "model", "display_name": "Model", "private": "model-secret"}
        self.assertTrue(capture_quota(json.dumps(state).encode(), self.app))
        forwarded = run.call_args.kwargs["input"]
        for secret in [b"private@example.com", b"private-token", b"private title", b"bucket-secret", b"model-secret"]:
            self.assertNotIn(secret, forwarded)

    @patch("agy_quota_bridge.subprocess.run")
    def test_empty_invalid_or_oversized_input_never_launches(self, run):
        self.write_info(True)
        for raw in [b"{}", b"[]", b"bad", b'{"quota":{}}', b"x" * 1_048_577]:
            self.assertFalse(capture_quota(raw, self.app))
        run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
