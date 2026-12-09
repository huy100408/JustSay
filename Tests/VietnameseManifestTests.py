#!/usr/bin/env python3
"""Verify catalog pins/sizes/SHA256 directly against official HF API (no token)."""
import concurrent.futures
import json
import pathlib
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[1]
source = (ROOT / "JustSay/Core/Whisper/ModelManager.swift").read_text()
official = re.search(r'let official = "([0-9a-f]{40})"', source).group(1)
pattern = r'model\("([^"\n]+)", "[^"\n]+", "([^"\n]+)", (official|"[0-9a-f]{40}"), (\d+), "([0-9a-f]{64})", "[^"\n]+", "[^"\n]+"\)'
entries = re.findall(pattern, source)
assert len(entries) == 8, entries

def check(entry):
    filename, repo, revision, size, digest = entry
    revision = official if revision == "official" else revision.strip('"')
    url = f"https://huggingface.co/api/models/{repo}/revision/{revision}?blobs=true"
    metadata = json.loads(subprocess.check_output(["curl", "-fsSL", "--retry", "3", url]))
    assert metadata["sha"] == revision
    item = next(x for x in metadata["siblings"] if x["rfilename"] == filename)
    assert item["lfs"]["size"] == int(size), (filename, item)
    assert item["lfs"]["sha256"] == digest, (filename, item)
    return {"filename": filename, "repo": repo, "revision": revision,
            "size": int(size), "sha256": digest, "card_license": (metadata.get("cardData") or {}).get("license")}

with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    verified = list(pool.map(check, entries))
print(json.dumps(verified, indent=2))
print(f"PASS {len(verified)} immutable Hugging Face artifacts match official LFS metadata")
