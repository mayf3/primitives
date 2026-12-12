"""Portable writing entry points. Use only temporary parents and synthetic data."""

from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from domains.writing import install_skill


MAIN = "writing-primitives"
VOICE = "natural-chinese-voice"
REFERENCES = {"references/VOICE_TEXTURE.md", "references/METHOD.md", "references/REVISION.md"}


class WritingSkillTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.parent = Path(temp.name)
        self.source = self.parent / "checkout"
        self.source.mkdir()
        self.script = self.source / "install_skill.py"
        shutil.copyfile(install_skill.__file__, self.script)
        shutil.copytree(install_skill.PACKAGES, self.source / "skills")

    def invoke(self, name, *args, success=True):
        result = subprocess.run(
            [sys.executable, "-I", "-B", str(self.script), name, "--into", ".", *args],
            cwd=self.parent, text=True, capture_output=True, timeout=15,
        )
        self.assertEqual(result.returncode == 0, success, result.stderr)
        return result

    def test_each_package_survives_removal_of_checkout(self):
        for name, refs in ((MAIN, set()), (VOICE, REFERENCES)):
            with self.subTest(name=name):
                self.invoke(name)
                self.invoke(name, "--check")
                offline = self.parent / "offline" / name
                offline.parent.mkdir()
                (self.parent / name).rename(offline)
                hidden = self.parent / "detached"
                self.source.rename(hidden)
                try:
                    self.assertEqual(list(offline.parent.iterdir()), [offline])
                    files = {p.relative_to(offline).as_posix() for p in offline.rglob("*") if p.is_file()}
                    self.assertEqual(files, refs | {"SKILL.md"})
                    entry = (offline / "SKILL.md").read_text(encoding="utf-8")
                    front, body = entry.split("---\n")[1:]
                    self.assertIn(f"name: {name}\n", front)
                    self.assertRegex(front, r"description: \S")
                    self.assertEqual(set(re.findall(r"\]\(([^)]+)\)", body)), refs)
                    for relative in files:
                        path = offline / relative
                        self.assertFalse(path.is_symlink())
                        text = path.read_text(encoding="utf-8")
                        self.assertTrue(text.strip())
                        for ref in re.findall(r"\]\(([^)]+)\)", text):
                            linked = (path.parent / ref).resolve(strict=True)
                            self.assertTrue(linked.is_relative_to(offline.resolve()))
                            self.assertTrue(linked.is_file())
                finally:
                    hidden.rename(self.source)
                    offline.rename(self.parent / name)
                    offline.parent.rmdir()

    def test_no_merge_or_repair_of_old_installation(self):
        old = self.parent / VOICE
        old.mkdir()
        (old / "SKILL.md").write_bytes(b"old")
        self.invoke(VOICE, success=False)
        self.invoke(VOICE, "--check", success=False)
        self.assertEqual([p.name for p in old.iterdir()], ["SKILL.md"])
        self.assertEqual((old / "SKILL.md").read_bytes(), b"old")

    def test_check_never_creates_or_repairs(self):
        self.invoke(MAIN, "--check", success=False)
        self.assertFalse((self.parent / MAIN).exists())
        self.invoke(MAIN)
        file = self.parent / MAIN / "SKILL.md"
        file.write_bytes(b"edited")
        self.invoke(MAIN, "--check", success=False)
        self.assertEqual(file.read_bytes(), b"edited")

    def test_missing_reference_or_extra_file_stops_before_install(self):
        package = self.source / "skills" / VOICE
        extra = package / "notes.md"
        extra.write_bytes(b"not in manifest")
        self.invoke(VOICE, success=False)
        self.assertFalse((self.parent / VOICE).exists())
        extra.unlink()
        (package / "references/METHOD.md").unlink()
        self.invoke(VOICE, success=False)
        self.assertFalse((self.parent / VOICE).exists())

    def test_links_cannot_substitute_for_local_package_files(self):
        old = self.parent / "old"
        old.mkdir()
        (self.parent / MAIN).symlink_to(old, target_is_directory=True)
        self.invoke(MAIN, success=False)
        self.assertEqual(list(old.iterdir()), [])
        self.invoke(VOICE)
        ref = self.parent / VOICE / "references/METHOD.md"
        ref.unlink()
        ref.symlink_to(self.source / "skills" / VOICE / "references/METHOD.md")
        self.invoke(VOICE, "--check", success=False)

    def test_copy_interruption_does_not_publish_entry(self):
        rename = Path.rename

        def interrupt_entry(path, dest):
            if dest.name == "SKILL.md":
                raise OSError("simulated interruption")
            return rename(path, dest)

        with patch.object(Path, "rename", interrupt_entry), self.assertRaises(OSError):
            install_skill.install(VOICE, self.parent)
        self.assertFalse((self.parent / VOICE / "SKILL.md").exists())
        self.invoke(VOICE, "--check", success=False)
        self.invoke(VOICE, success=False)

    def test_switch_back_does_not_change_original_entry(self):
        old = self.parent / "original" / MAIN
        old.mkdir(parents=True)
        (old / "SKILL.md").write_bytes(b"prior version")
        self.invoke(MAIN)
        selected = self.parent / MAIN
        self.assertNotEqual((selected / "SKILL.md").read_bytes(), b"prior version")
        selected = old
        self.assertEqual((selected / "SKILL.md").read_bytes(), b"prior version")
