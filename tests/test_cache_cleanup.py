"""Offline checks for cache cleanup filters and age guards."""

import io
import json
import os
import sys
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import prune_cache as cache


class CacheTests(unittest.TestCase):
    def test_filters(self):
        name = "cache-KernelSU-Next-v3-OnePlus-Ace6-6.6.118-C16-android15-6.6.118-123.tzst"
        for scope in ("OnePlus-Ace6", "C16", "android15-6.6", "ALL"):
            self.assertTrue(cache.matches("ccache-cache", name, scope))
        for scope in ("OnePlus-Ace", "C15", "android15-6.1"):
            self.assertFalse(cache.matches("ccache-cache", name, scope))
        self.assertTrue(cache.matches("toolchain-cache", "clang-tools-abc.tar.gz", "abc"))
        self.assertFalse(cache.matches("toolchain-cache", "clang-tools-abc.tar.gz", "clang"))
        self.assertFalse(cache.matches("toolchain-cache", "other-abc.tar.gz", "ALL"))

    def test_incomplete_sets_and_age(self):
        def asset(part, when="2020-01-01T00:00:00Z"):
            return dict(name="rust-abc.tar.gz" + part, created_at=when)

        def candidates(*parts, mode="incomplete"):
            return cache.select(parts, "toolchain-cache", mode, "ALL", datetime(2024, 1, 1, tzinfo=timezone.utc))[0]

        aa, ab, ac = (asset(".part" + s) for s in ("aa", "ab", "ac"))
        self.assertEqual(candidates(aa, ab), [])
        self.assertEqual(candidates(ab), [ab])
        self.assertEqual(candidates(aa, ac), [aa, ac])
        self.assertEqual(candidates(asset(""), ac), [])
        self.assertEqual(candidates(aa, ab, mode="all"), [aa, ab])
        self.assertEqual(candidates(aa, asset(".partac", "bad")), [])
        self.assertEqual(candidates(aa, asset(".partac", "2024-01-01T00:00:00Z")), [])
        self.assertEqual(candidates(ab, mode="off"), [])

    @patch.dict(os.environ, {"BUCKET": "toolchain-cache", "MODE": "all"}, clear=True)
    def test_default_dry_run(self):
        assets = [dict(id=1, name="clang-a.tar.gz", created_at="2020-01-01T00:00:00Z")]
        with patch.object(sys, "stdin", io.StringIO(json.dumps(assets))), patch.object(cache.subprocess, "run") as run:
            cache.main()
            run.assert_not_called()
