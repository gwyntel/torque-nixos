from __future__ import annotations

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

MODULE = Path(__file__).resolve().parents[1] / "torque" / "prune_backups.py"
SPEC = importlib.util.spec_from_file_location("prune_backups", MODULE)
assert SPEC is not None and SPEC.loader is not None
prune_backups = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(prune_backups)
prune = prune_backups.prune


def pair(root: Path, name: str, *, valid: bool = True) -> Path:
    path = root / name
    path.mkdir(parents=True)
    manifest = {
        "pair": {
            "one_to_one": True,
            "cold_columns_subset_of_hot": True,
            "union_distinct_ids": 10,
            "arithmetic_union": 10,
        }
    }
    if not valid:
        manifest["pair"]["one_to_one"] = False
    (path / "backup-pair-manifest.json").write_text(json.dumps(manifest))
    (path / "hot.db").write_bytes(b"x")
    return path


class PruneBackupsTests(unittest.TestCase):
    def test_keeps_newest_seven_verified_pairs(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for day in range(1, 11):
                pair(root, f"202612{day:02d}T050000Z")
            removed = prune(root)
            self.assertEqual(removed, [f"202612{day:02d}T050000Z" for day in range(3, 0, -1)])
            names = sorted(p.name for p in root.iterdir())
            self.assertEqual(names, [f"202612{day:02d}T050000Z" for day in range(4, 11)])

    def test_leaves_unverified_and_unexpected_paths_untouched(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for day in range(1, 10):
                pair(root, f"202612{day:02d}T050000Z")
            suspect = pair(root, "20261299T050000Z", valid=False)
            unexpected = root / "important-not-a-pair"
            unexpected.mkdir()
            removed = prune(root)
            self.assertNotIn(suspect.name, removed)
            self.assertTrue(suspect.exists())
            self.assertTrue(unexpected.exists())
            self.assertEqual(len([p for p in root.iterdir() if p.name.startswith("2026") and p.name != suspect.name]), 7)

    def test_invalid_keep_count_fails_before_deletion(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            pair(root, "20261201T050000Z")
            with self.assertRaises(ValueError):
                prune(root, keep=0)
            self.assertEqual(len(list(root.iterdir())), 1)


if __name__ == "__main__":
    unittest.main()
