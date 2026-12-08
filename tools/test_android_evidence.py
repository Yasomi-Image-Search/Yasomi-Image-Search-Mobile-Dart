import json
from pathlib import Path
import struct
import tempfile
import unittest
import zlib

from verify_android_evidence import verify_png, verify_workflow


class EvidenceTests(unittest.TestCase):
    def test_partial_or_run_as_error_is_never_an_image(self):
        def chunk(kind, payload):
            return (struct.pack(">I", len(payload)) + kind + payload
                    + struct.pack(">I", zlib.crc32(kind + payload)))
        png = (b"\x89PNG\r\n\x1a\n"
               + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
               + chunk(b"IDAT", zlib.compress(b"\x00\x00\x00\x00"))
               + chunk(b"IEND", b""))
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "capture.png"
            path.write_bytes(png)
            verify_png(path)
            for broken in [png[:-1], png[:-12], png + b"extra",
                           b"run-as: unknown package: org.yasomi.yasomi_mobile\n"]:
                path.write_bytes(broken)
                with self.assertRaises(ValueError):
                    verify_png(path)

    def test_only_completed_workflow_can_be_evidence(self):
        result = {key: True for key in ["success", "controller_workflow",
            "favorite_persisted", "collection_restored", "cover_restored",
            "history_persisted", "private_history_excluded_from_backup"]}
        result.update(results=20, download_bytes=10, workload="controlled fixture")
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "workflow.json"
            path.write_text(json.dumps(result))
            verify_workflow(path)
            result["cover_restored"] = False
            result["success"] = False
            path.write_text(json.dumps(result))
            verify_workflow(path, require_success=False)
            with self.assertRaises(ValueError):
                verify_workflow(path)
            path.write_text("run-as: unknown package")
            with self.assertRaises(ValueError):
                verify_workflow(path, require_success=False)
            with self.assertRaises(ValueError):
                verify_workflow(path)


if __name__ == "__main__":
    unittest.main()