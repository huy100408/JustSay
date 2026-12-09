#!/bin/bash
# Local-only HF -> GGML conversion. No credentials and no runtime Python in JustSay.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "${1:-}" == --help || $# == 0 ]]; then
  cat <<'HELP'
Usage: bash scripts/convert_phowhisper.sh vinai/PhoWhisper-{tiny,base,small,medium,large} [--check] [--revision COMMIT] [--output DIR]
Uses whisper.cpp's convert-h5-to-ggml.py (NOT convert-pt-to-ggml.py).
--check resolves official HF metadata and prints the immutable conversion plan only.
Set PYTHON to a Python 3.10–3.12 environment containing:
  torch==2.6.0 transformers==4.51.3 numpy==2.2.5
Set WHISPER_CPP to an existing checkout at the required pin, or run scripts/setup_whisper.sh.
Default output: build/phowhisper/<edition>/output/ggml-model.bin (F16, not quantized).
The script verifies HF LFS SHA256s, records source pins, copies upstream licenses,
and never downloads executable code from the model repository.
HELP
  exit 0
fi
REPO="$1"; shift
[[ "$REPO" =~ ^vinai/PhoWhisper-[a-zA-Z0-9_-]+$ ]] || { echo 'Expected a vinai/PhoWhisper-* repository.' >&2; exit 2; }
CHECK=0; REVISION=main; OUTPUT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) CHECK=1; shift ;;
    --revision) REVISION="${2:?Missing revision}"; shift 2 ;;
    --output) OUTPUT="${2:?Missing output directory}"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done
[[ "$REVISION" == main || "$REVISION" =~ ^[0-9a-f]{40}$ ]] || { echo 'Revision must be main or a full immutable commit.' >&2; exit 2; }
PYTHON="${PYTHON:-python3}"
export ROOT REPO CHECK REVISION OUTPUT
export WHISPER_CPP="${WHISPER_CPP:-$ROOT/build/whisper-src}"
PYTHONPATH= PYTHONNOUSERSITE=1 "$PYTHON" - <<'PY'
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess

PIN = "a8d002cfd879315632a579e73f0148d06959de36"
OPENAI_PIN = "31243bad24cc746f07d4c8bfdd2d974872cb1803"
repo = os.environ["REPO"]
revision = os.environ["REVISION"]

def retrieve(url):
    return subprocess.check_output(["curl", "--fail", "--location", "--silent", "--show-error", "--retry", "3", url])

metadata = json.loads(retrieve(f"https://huggingface.co/api/models/{repo}/revision/{revision}?blobs=true"))
revision = metadata["sha"]
if len(revision) != 40 or any(c not in "0123456789abcdef" for c in revision):
    raise SystemExit("HF did not supply an immutable revision")
print(f"Model: {repo}@{revision}", flush=True)
print(f"Converter: whisper.cpp@{PIN} models/convert-h5-to-ggml.py", flush=True)
print(f"Mel assets: openai/whisper@{OPENAI_PIN}", flush=True)
if os.environ["CHECK"] == "1":
    raise SystemExit(0)
for package in ("torch", "transformers", "numpy"):
    if importlib.util.find_spec(package) is None:
        raise SystemExit(f"Missing {package}; set PYTHON to an environment with torch==2.6.0 transformers==4.51.3 numpy==2.2.5 (see --help)")
source = Path(os.environ["WHISPER_CPP"])
head = subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip()
if head != PIN:
    raise SystemExit("Unexpected whisper.cpp revision; refusing unverified conversion tools")
# Reject modified converter code even if HEAD is correct.
converter = "models/convert-h5-to-ggml.py"
if subprocess.check_output(["git", "-C", str(source), "status", "--porcelain", "--", converter]):
    raise SystemExit("Modified upstream converter; refusing to run")
work = Path(os.environ["ROOT"]) / "build" / "phowhisper" / repo.split("/")[-1]
checkpoint = work / "checkpoint"
assets = work / "openai-whisper"
output = Path(os.environ["OUTPUT"]) if os.environ["OUTPUT"] else work / "output"
for path in (checkpoint, assets / "whisper" / "assets", output):
    path.mkdir(parents=True, exist_ok=True)
files = metadata["siblings"]
# Download only data required by the HF converter; never Python from the model repo.
selected = [x for x in files if "/" not in x["rfilename"] and
            (x["rfilename"].endswith(".json") or x["rfilename"] in ("pytorch_model.bin", "LICENSE", "LICENSE.md", "README.md"))]
if not any(x["rfilename"] == "pytorch_model.bin" for x in selected):
    raise SystemExit("Expected PyTorch checkpoint absent; no format is silently substituted")
for item in selected:
    name = item["rfilename"]
    destination = checkpoint / name
    expected = item.get("lfs", {}).get("sha256")
    def valid():
        if not destination.exists():
            return False
        if destination.stat().st_size != item["size"]:
            return False
        if expected:
            with destination.open("rb") as stream:
                return hashlib.file_digest(stream, "sha256").hexdigest() == expected
        # Non-LFS metadata uses git's blob SHA1, not the raw file SHA1.
        body = destination.read_bytes()
        return hashlib.sha1(f"blob {len(body)}\0".encode() + body).hexdigest() == item["blobId"]
    if not valid():
        temporary = destination.with_suffix(destination.suffix + ".partial")
        # Curl resumes an interrupted transfer; a stale/corrupt partial is never installed.
        subprocess.run(["curl", "--fail", "--location", "--retry", "3", "--continue-at", "-",
                        "--output", str(temporary), f"https://huggingface.co/{repo}/resolve/{revision}/{name}"], check=True)
        temporary.replace(destination)
        if not valid():
            destination.unlink(missing_ok=True)
            raise SystemExit(f"Integrity failure: {name}")
for remote, destination in [
    ("whisper/assets/mel_filters.npz", assets / "whisper/assets/mel_filters.npz"),
    ("LICENSE", output / "openai-whisper-LICENSE")]:
    destination.write_bytes(retrieve(f"https://raw.githubusercontent.com/openai/whisper/{OPENAI_PIN}/{remote}"))
# PhoWhisper's upstream BSD-3-Clause notice; source repo may use LICENSE in README.
license_data = retrieve("https://raw.githubusercontent.com/VinAIResearch/PhoWhisper/b06f1937995cfee75b9e4ad3e2ae0798faf1a562/LICENSE")
(output / "PhoWhisper-LICENSE").write_bytes(license_data)
(output / "whisper.cpp-LICENSE").write_bytes((source / "LICENSE").read_bytes())
import sys
conversion_environment = os.environ.copy()
conversion_environment.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1")
subprocess.run([sys.executable, str(source / converter), str(checkpoint), str(assets), str(output)],
               check=True, env=conversion_environment)
result = output / "ggml-model.bin"
if not result.exists() or result.stat().st_size < 1024:
    raise SystemExit("Converter did not produce a GGML checkpoint")
with result.open("rb") as stream:
    digest = hashlib.file_digest(stream, "sha256").hexdigest()
manifest = {"repository": repo, "revision": revision, "whisper_cpp": PIN,
            "openai_whisper": OPENAI_PIN, "format": "GGML F16", "size": result.stat().st_size,
            "sha256": digest, "source_metadata": metadata}
(output / "conversion-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
print(f"Verified conversion: {result}\nSHA256: {digest}", flush=True)
PY
