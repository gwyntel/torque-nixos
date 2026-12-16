#!/usr/bin/env python3
"""只清理已驗之舊成對備份；異常目錄不碰。"""

from __future__ import annotations

import json
import re
import shutil
from pathlib import Path

NAME = re.compile(r"\d{8}T\d{6}Z\Z")
KEEP = 7


def verified_pair(path: Path) -> bool:
    if path.is_symlink() or not path.is_dir() or not NAME.fullmatch(path.name):
        return False
    manifest_path = path / "backup-pair-manifest.json"
    if manifest_path.is_symlink() or not manifest_path.is_file():
        return False
    try:
        manifest = json.loads(manifest_path.read_text())
        pair = manifest["pair"]
        union = pair["union_distinct_ids"]
        return (
            pair.get("one_to_one") is True
            and pair.get("cold_columns_subset_of_hot") is True
            and type(union) is int
            and union > 0
            and pair.get("arithmetic_union") == union
        )
    except (OSError, ValueError, KeyError, TypeError):
        return False


def prune(root: Path, keep: int = KEEP) -> list[str]:
    if keep < 1:
        raise ValueError("keep must be at least one")
    root.mkdir(parents=True, exist_ok=True)
    pairs = sorted(
        (path for path in root.iterdir() if verified_pair(path)),
        key=lambda path: path.name,
        reverse=True,
    )
    removed = []
    for old in pairs[keep:]:
        shutil.rmtree(old)
        removed.append(old.name)
    return removed


def main() -> int:
    import argparse

    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path("/var/lib/torque/backups"))
    parser.add_argument("--keep", type=int, default=KEEP)
    args = parser.parse_args()
    removed = prune(args.root, args.keep)
    print(json.dumps({"result": "pass", "kept": args.keep, "removed": removed}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
