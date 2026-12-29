#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

import importlib.util
import io
import json
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "Resources/FileTools/converter.py"
# The build copies the script's folder into the app, and a cache there names this Mac's folders.
sys.dont_write_bytecode = True
SPEC = importlib.util.spec_from_file_location("bento_converter", SCRIPT)
converter = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(converter)


class ConversionTests(unittest.TestCase):
    def test_archive_conversion_rejects_duplicate_normalized_names(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "reports.zip"
            with converter.zipfile.ZipFile(source, "w") as archive:
                archive.writestr("folder/report.txt", "first report")
                archive.writestr("./folder/report.txt", "second report")
            with self.assertRaisesRegex(ValueError, "duplicate path"):
                converter.convert(source, "archive_tar", "best", root)
            self.assertEqual(list(root.iterdir()), [source])

    def test_archive_conversion_keeps_updated_tar_members(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "reports.tar"
            for mode, text in (("w", b"first"), ("a", b"revised")):
                with converter.tarfile.open(source, mode) as archive:
                    member = converter.tarfile.TarInfo("report.txt")
                    member.size = len(text)
                    archive.addfile(member, io.BytesIO(text))
            converted = root / "reports.tar.gz"
            converter.archive(source, "tar.gz", converted)
            with converter.tarfile.open(converted) as archive:
                self.assertEqual(archive.getnames(), ["report.txt", "report.txt"])
                self.assertEqual(archive.extractfile("report.txt").read(), b"revised")

    def test_single_file_publish_without_hard_links(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "settings.json"
            source.write_text('{"key": 1}')
            existing = root / "settings (converted).plist"
            existing.write_bytes(b"kept")
            with patch.object(converter.os, "link", side_effect=OSError("hard links unavailable")):
                result = converter.convert(source, "data_plist", "best", root)
            self.assertEqual(Path(result["output"]).name, "settings (converted 2).plist")
            self.assertEqual(existing.read_bytes(), b"kept")

    def test_archive_conversion_preserves_executable_files(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            script = root / "run.sh"
            script.write_text("exit 0")
            script.chmod(0o755)
            source = root / "scripts.tar"
            with converter.tarfile.open(source, "w") as archive:
                archive.add(script, arcname=script.name)
            zipped = Path(converter.convert(source, "archive_zip", "best", root)["output"])
            restored = Path(converter.convert(zipped, "archive_tar", "best", root)["output"])
            with converter.tarfile.open(restored) as archive:
                self.assertTrue(archive.getmember(script.name).mode & 0o100)


class AirDropRuleTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.home = Path(temporary.name)
        self.downloads = self.home / "Downloads"
        self.downloads.mkdir()
        self.since = time.time() - 1

    def video(self, name, origin="sharingd"):
        source = self.downloads / name
        source.write_bytes(b"source media")
        subprocess.run(
            ["/usr/bin/xattr", "-w", "com.apple.quarantine", f"0081;0;{origin};fixture", source],
            check=True,
        )
        return source

    def scan(self):
        def fake_media(source, target, kind, quality, output):
            self.assertEqual((target, kind, quality), ("mp4", "video", "best"))
            output.write_bytes(b"converted media")

        with (
            patch.object(converter, "HOME", self.home),
            patch.object(converter, "FFMPEG", "ffmpeg"),
            patch.object(converter, "FFPROBE", "ffprobe"),
            patch.object(converter, "legacy_airdrop_status", return_value=False),
            patch.object(converter, "media", side_effect=fake_media) as media,
        ):
            result = converter.airdrop_scan(self.downloads, self.since, now=time.time() + 16)
            return result, media.call_count

    def test_waits_for_legacy_job_before_touching_downloads(self):
        with patch.object(converter, "legacy_airdrop_status", return_value=True):
            missing = self.downloads / "unavailable"
            self.assertEqual(converter.watch_airdrop(missing, self.since), converter.waiting_for_legacy())

    def test_converts_once_preserving_original_and_name_collision(self):
        source = self.video("Clip.mov")
        existing = self.downloads / "Clip.mp4"
        existing.write_bytes(b"unrelated file")
        web_download = self.video("Browser.mov", origin="Safari")
        result, calls = self.scan()
        self.assertEqual(calls, 1)
        self.assertEqual(result["status"], "Converted one AirDrop item.")
        copy = self.downloads / "Clip (converted).mp4"
        self.assertEqual(copy.read_bytes(), b"converted media")
        self.assertEqual(source.read_bytes(), b"source media")
        self.assertEqual(existing.read_bytes(), b"unrelated file")
        self.assertFalse(web_download.with_suffix(".mp4").exists())

        self.assertEqual(self.scan()[1], 0)
        self.assertEqual(set(self.downloads.glob("*.mp4")), {existing, copy})

    def test_skips_media_already_processed_by_legacy_job(self):
        source = self.video("Finished.mov")
        state = self.home / "Library/Application Support/AirDrop Converter/state.json"
        state.parent.mkdir(parents=True)
        state.write_text(json.dumps({"files": {
            source.name: {"done": True, "sig": converter.air_signature(source)},
        }}))
        self.assertEqual(self.scan()[1], 0)
        self.assertFalse(source.with_suffix(".mp4").exists())


if __name__ == "__main__":
    unittest.main()
