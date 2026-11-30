"""Forward agy quota snapshots only to an app that supports headless capture."""

import json
import plistlib
import subprocess
from pathlib import Path


def capture_quota(raw, app_path=Path("/Applications/CodexMonitor.app")):
    if not isinstance(raw, bytes) or len(raw) > 1_048_576:
        return False
    try:
        state = json.loads(raw)
        if not isinstance(state, dict) or not isinstance(state.get("quota"), dict) or not state["quota"]:
            return False
        bucket_fields = {"remaining_fraction", "remaining_amount", "disabled", "reset_at", "reset_time", "resets_at", "reset_at_ms", "reset_time_ms"}
        payload = {"quota": {
            bucket_id: {key: value for key, value in bucket.items() if key in bucket_fields}
            for bucket_id, bucket in state["quota"].items() if isinstance(bucket, dict)
        }}
        if isinstance(state.get("plan_tier"), str):
            payload["plan_tier"] = state["plan_tier"]
        if isinstance(state.get("model"), dict):
            payload["model"] = {key: value for key, value in state["model"].items()
                                if key in ("id", "display_name") and isinstance(value, str)}
        quota_input = json.dumps(payload, separators=(",", ":"), allow_nan=False).encode()
        app_path = Path(app_path)
        with (app_path / "Contents/Info.plist").open("rb") as stream:
            info = plistlib.load(stream)
        if info.get("CodexMonitorSupportsAgyQuotaCapture") is not True:
            return False
        result = subprocess.run(
            [str(app_path / "Contents/MacOS/CodexMonitor"), "--capture-agy-quota"],
            input=quota_input,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=0.8,
        )
        return result.returncode == 0
    except (OSError, ValueError, subprocess.SubprocessError):
        return False
