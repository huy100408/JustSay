#!/usr/bin/env python3
"""Fail closed before any GitHub push; never print detected values."""
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def git(*args):
    return subprocess.check_output(["git", "-C", str(ROOT), *args])


mode = sys.argv[1] if len(sys.argv) > 1 else "--staged"
if mode not in {"--staged", "--head"}:
    raise SystemExit("usage: scripts/audit_public.py [--staged|--head]")
index = mode == "--staged"
paths = git("ls-files", "--cached", "-z") if index else git("ls-tree", "-r", "--name-only", "-z", "HEAD")
names = [p.decode() for p in paths.split(b"\0") if p]
if not names:
    raise SystemExit("No public files to audit")
required_ignores = ["Config/Company.xcconfig", "build/probe", "dist/JustSay-Company.dmg", "test.dmg",
                    ".build/probe", "DerivedData/probe", "test.bin", "test.gguf", "models/probe", ".DS_Store"]
for item in required_ignores:
    if subprocess.run(["git", "-C", str(ROOT), "check-ignore", "--quiet", "--no-index", "--", item]).returncode:
        raise SystemExit(f"Missing ignore: {item}")
patterns = {
    "service key": rb"\b(?:sk-|sk_live_|gh[pousr]_|github_pat_|xox[baprs]-|AIza)[A-Za-z0-9_-]{16,}",
    "key material": rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----",
    "cloud key": rb"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b",
    "URL credentials": rb"https?://[^\s/:@\"']+:[^\s/@\"']{4,}@",
}
secret_path = ROOT / "Config/Company.xcconfig"
if secret_path.is_file():
    url = re.search(r"^JUSTSAY_COMPANY_ENDPOINT\s*=\s*(https?[^\r\n]+)", secret_path.read_text(), re.M)
    if url:
        from urllib.parse import urlsplit
        host = urlsplit(url[1].strip().replace("$()", "")).hostname
        if host and not host.endswith(".invalid"):
            patterns["private gateway"] = re.escape(host.encode())
findings = []
for name in names:
    p = pathlib.PurePosixPath(name)
    if name == "Config/Company.xcconfig" or p.name.startswith((".env", "JustSay-Company.dmg")) or p.name == ".DS_Store" or p.suffix.lower() in {".dmg", ".bin", ".gguf", ".p12", ".key", ".pem"} or any(x in p.parts for x in ("build", "dist", ".build", "DerivedData", "models")):
        findings.append((name, "private or generated file"))
        continue
    data = git("show", (":" if index else "HEAD:") + name)
    if len(data) > 10_000_000:
        findings.append((name, "unexpected large file"))
    for label, pattern in patterns.items():
        if re.search(pattern, data, re.I if label == "private gateway" else 0):
            findings.append((name, label))
for path, issue in findings:
    print(f"{issue}: {path}", file=sys.stderr)
if findings:
    raise SystemExit(1)
print(f"Public audit passed: {len(names)} files, Company override and artifacts excluded")
