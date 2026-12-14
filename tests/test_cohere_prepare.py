import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).parents[1] / "WhisprStream" / "Resources"))
import cohere_prepare as prep


class CoherePreparationTests(unittest.TestCase):
    def test_cache_is_shared_and_clear_preserves_all_outputs(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            with patch.object(prep, "ensure_source") as fetch, patch.object(prep, "quantize"):
                for bits in (4, 6, 8):
                    prep.prepare(root, str(bits))
                self.assertEqual({c.args[0] for c in fetch.call_args_list}, {root / prep.SOURCE})
                prep.prepare(root, "clear")
                self.assertFalse((root / prep.SOURCE).exists())
                self.assertEqual(len(list(root.glob("Cohere Transcribe*"))), 3)
                with self.assertRaises(ValueError):
                    prep.prepare(root, "4")

    def test_conversion_failure_never_publishes_partial_model(self):
        with TemporaryDirectory() as tmp, patch.object(prep, "ensure_source"), \
                patch.object(prep, "quantize", side_effect=RuntimeError("failed")):
            root = Path(tmp)
            with self.assertRaises(RuntimeError):
                prep.prepare(root, "8")
            self.assertFalse(list(root.glob("Cohere Transcribe*")))
            self.assertFalse(list(root.glob(".cohere-*")))

    def test_clear_refuses_unmanaged_directory(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / prep.SOURCE).mkdir()
            with self.assertRaises(ValueError):
                prep.prepare(root, "clear")
            self.assertTrue((root / prep.SOURCE).is_dir())
