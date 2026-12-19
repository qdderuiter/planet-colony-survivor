"""Regression cases for repository hygiene, using a disposable source tree."""

import contextlib
import io
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import lint_repo


class RepoHygieneTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.script = self.root / "scripts/goal_summary.gd"
        self.script.parent.mkdir()
        self.script.write_text("class_name GoalSummary\nextends RefCounted\n## Collection progress.\n")
        self.script.with_suffix(".gd.uid").touch()

    def lint(self):
        output = io.StringIO()
        files = [path for path in self.root.rglob("*") if path.is_file()]
        with patch.object(lint_repo, "ROOT", self.root), patch.object(
            lint_repo, "_tracked_files", return_value=files
        ), contextlib.redirect_stderr(output), contextlib.redirect_stdout(output):
            result = lint_repo.main()
        return result, output.getvalue()

    def test_complete_script(self):
        self.assertEqual(self.lint()[0], 0)

    def test_missing_uid(self):
        self.script.with_suffix(".gd.uid").unlink()
        self.assertIn("missing sibling goal_summary.gd.uid", self.lint()[1])

    def test_missing_purpose(self):
        self.script.write_text("class_name GoalSummary\nextends RefCounted\n")
        self.assertIn("purpose comment", self.lint()[1])

    def test_blank_purpose(self):
        self.script.write_text("extends RefCounted\n##  \n")
        self.assertIn("purpose comment", self.lint()[1])

    def test_model_metadata(self):
        model = self.root / "assets/models/pole.glb"
        model.parent.mkdir(parents=True)
        model.touch()
        self.assertIn("missing sibling pole.glb.import", self.lint()[1])

    def test_broken_document_reference(self):
        (self.root / "README.md").write_text("[Removed](missing.md#section)")
        self.assertIn("broken relative link", self.lint()[1])

    def test_code_examples_are_not_links(self):
        (self.root / "README.md").write_text('`g["render"](d)`')
        self.assertEqual(self.lint()[0], 0)

    def test_untyped_method(self):
        with self.script.open("a") as source:
            source.write("func remaining_for(count: int):\n\treturn count\n")
        self.assertIn("missing function return type", self.lint()[1])

    def test_legacy_mockup(self):
        folder = self.root / "docs/art-direction/mockups"
        folder.mkdir(parents=True)
        (folder / "281.png").touch()
        self.assertEqual(self.lint()[0], 0)

    def test_missing_mockup_view(self):
        folder = self.root / "docs/art-direction/mockups/281"
        folder.mkdir(parents=True)
        for name in ("spec.md", "game.png", "elevations.png", "three-quarter.png", "top.png"):
            (folder / name).touch()
        self.assertIn("missing scale.png", self.lint()[1])
        (folder / "scale.png").touch()
        self.assertEqual(self.lint()[0], 0)

    def test_scratch_file(self):
        (self.root / "tmp_capture.png").touch()
        self.assertIn("scratch screenshot", self.lint()[1])

    def test_indentation_ignores_multiline_text(self):
        with self.script.open("a") as source:
            source.write('const LABEL := """\n text\n"""\n')
        self.assertEqual(self.lint()[0], 0)
        with self.script.open("a") as source:
            source.write("func run() -> void:\n pass\n")
        self.assertIn("use tabs", self.lint()[1])
