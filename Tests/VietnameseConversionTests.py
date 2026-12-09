#!/usr/bin/env python3
import pathlib
import subprocess
ROOT = pathlib.Path(__file__).resolve().parents[1]
script = ROOT / "scripts/convert_phowhisper.sh"
help_result = subprocess.run(["bash", str(script), "--help"], capture_output=True, text=True)
assert help_result.returncode == 0, help_result.stderr
assert "convert-h5-to-ggml.py" in help_result.stdout
bad = subprocess.run(["bash", str(script), "other/not-PhoWhisper"], capture_output=True, text=True)
assert bad.returncode != 0
assert "vinai/PhoWhisper-" in bad.stderr
plan = subprocess.run(["bash", str(script), "vinai/PhoWhisper-tiny", "--check"], capture_output=True, text=True)
assert plan.returncode == 0, plan.stderr
assert "a8d002cfd879315632a579e73f0148d06959de36" in plan.stdout
assert "cc51d32be916efebde04ff549854fa1741cb5c02" in plan.stdout
assert "convert-h5-to-ggml.py" in plan.stdout
print("PASS conversion CLI validation, immutable source pins and HF converter selection")
