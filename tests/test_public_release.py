#!/usr/bin/env python3
"""Fail-closed audit for files intended for public release.

Checks tracked source files for credential shapes, real SSH keys, tailnet
hostnames, private/CGNAT addresses, and local data artifacts. The patterns are
expressed structurally so the scanner does not itself contain a disclosure.
"""

from __future__ import annotations

import argparse
import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

RULES = [
    ("private key block", re.compile(r"-----BEGIN (?:[A-Z0-9]+\s+)?PRIVATE KEY-----")),
    ("Tailscale credential", re.compile(r"tskey-(?:api|auth|client)-[A-Za-z0-9_-]{6,}")),
    ("GitHub credential", re.compile(r"(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})")),
    ("generic API credential", re.compile(r"\bsk-[A-Za-z0-9_-]{24,}")),
    ("literal bearer credential", re.compile(
        r"(?i)\bAuthorization\s*:\s*Bearer\s+(?!<|\$|REPLACE)[A-Za-z0-9._~+/=-]{16,}")),
    ("concrete SSH public key", re.compile(
        r"\bssh-(?:ed25519|rsa)\s+AAAA[A-Za-z0-9+/=]{20,}")),
    ("private tailnet hostname", re.compile(
        r"\b[a-z0-9-]+(?:\.[a-z0-9-]+)*\.ts\.net\b", re.I)),
    ("private IPv4 address", re.compile(
        r"\b(?:10|192\.168|172\.(?:1[6-9]|2\d|3[01]))\.\d{1,3}\.\d{1,3}\b")),
    ("CGNAT IPv4 address", re.compile(
        r"\b100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d{1,3}\.\d{1,3}\b")),
]

FORBIDDEN_SUFFIXES = (
    ".env", ".db", ".db-wal", ".db-shm", ".sqlite", ".sqlite3", ".zst",
    ".tar", ".tar.gz", ".tar.xz", ".tgz", ".key", ".pem",
)
SKIP_PARTS = {".git", "__pycache__", ".direnv", "result"}


def iter_files(root: Path):
    for path in sorted(root.rglob("*")):
        if not path.is_file() or path.is_symlink():
            continue
        if any(part in SKIP_PARTS for part in path.relative_to(root).parts):
            continue
        yield path


def scan(root: Path):
    findings = []
    for path in iter_files(root):
        rel = path.relative_to(root)
        if path.name == ".env" or path.name.startswith(".env.") or path.suffix.lower() in FORBIDDEN_SUFFIXES \
                or any(path.name.endswith(suffix) for suffix in FORBIDDEN_SUFFIXES):
            findings.append((str(rel), 0, "local data or credential artifact"))
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            findings.append((str(rel), 0, "non-text file in public source tree"))
            continue
        for lineno, line in enumerate(text.splitlines(), 1):
            for label, pattern in RULES:
                if pattern.search(line):
                    findings.append((str(rel), lineno, label))
    return findings


def self_test():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        samples = {
            "private.txt": "-----BEGIN " + "OPENSSH PRIVATE KEY-----",
            "tailscale.txt": "tskey-" + "auth-" + ("A" * 20),
            "github.txt": "gh" + "p_" + ("B" * 30),
            "generic-api.txt": "sk-" + ("D" * 24),
            "bearer.txt": "Authorization: Bearer " + ("E" * 20),
            "ssh.txt": "ssh-ed25519 " + "AAAA" + ("C" * 30),
            "tailnet.txt": "node." + "example" + ".ts.net",
            "lan.txt": "192." + "168.1.2",
            "cgnat.txt": "100." + "64.1.2",
        }
        for name, value in samples.items():
            (root / name).write_text(value + "\n")
        found = scan(root)
        labels = {item[2] for item in found}
        expected = {label for label, _ in RULES}
        missing = expected - labels
        if missing:
            raise SystemExit(f"self-test failed; scanner missed: {sorted(missing)}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
    findings = scan(args.root.resolve())
    if findings:
        for path, lineno, label in findings:
            print(f"{path}:{lineno}: {label}", file=sys.stderr)
        return 1
    print(f"PASS: public-release audit clean ({args.root.resolve()})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
