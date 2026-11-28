import importlib.util
import pathlib
import tempfile
import unittest
from unittest.mock import patch


SCRIPT = pathlib.Path(__file__).resolve().parents[1] / "scripts" / "files.py"
spec = importlib.util.spec_from_file_location("lcars_files", SCRIPT)
files = importlib.util.module_from_spec(spec)
spec.loader.exec_module(files)


class FileMutationTests(unittest.TestCase):
    def test_rename_preserves_existing_destination(self):
        with tempfile.TemporaryDirectory() as temporary:
            folder = pathlib.Path(temporary)
            original = folder / "original.txt"
            existing = folder / "existing.txt"
            original.write_text("first")
            existing.write_text("second")
            with self.assertRaisesRegex(ValueError, "already exists"):
                files.rename_entry(original, existing.name)
            self.assertEqual(original.read_text(), "first")
            self.assertEqual(existing.read_text(), "second")

    def test_rename_directory_and_reject_invalid_names(self):
        with tempfile.TemporaryDirectory() as temporary:
            folder = pathlib.Path(temporary) / "old"
            folder.mkdir()
            (folder / "child.txt").write_text("data")
            result = files.rename_entry(folder, "new")
            self.assertEqual(result["newPath"], str(folder.with_name("new")))
            self.assertEqual((folder.with_name("new") / "child.txt").read_text(), "data")
            with self.assertRaisesRegex(ValueError, "valid"):
                files.rename_entry(folder.with_name("new"), "../bad")

    def test_trash_uses_recoverable_gio_operation(self):
        with tempfile.TemporaryDirectory() as temporary:
            target = pathlib.Path(temporary) / "sample.txt"
            target.write_text("data")
            with patch.object(files.subprocess, "run") as run:
                run.return_value.returncode = 0
                self.assertEqual(files.trash_entry(target), {"trashed": True})
                run.assert_called_once_with(
                    ["gio", "trash", "--", str(target)], capture_output=True,
                    text=True, timeout=30, check=False)

    def test_restore_uses_trash_uri_and_rejects_regular_files(self):
        uri = "trash:///sample.txt"
        self.assertEqual(files.location(uri), uri)
        with patch.object(files, "trash_preview", return_value={"original": "/home/test/sample.txt"}), \
                patch.object(files.subprocess, "run") as run:
            run.return_value.returncode = 0
            self.assertEqual(files.restore_entry(uri),
                             {"restoredPath": "/home/test/sample.txt"})
            run.assert_called_once_with(["gio", "trash", "--restore", uri],
                                        capture_output=True, text=True, timeout=30,
                                        check=False)
        with self.assertRaisesRegex(ValueError, "Select an item"):
            files.restore_entry("/home/test/sample.txt")
