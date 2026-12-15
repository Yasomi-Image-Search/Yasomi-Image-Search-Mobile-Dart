"""Validate fresh hosted Android evidence before accepting or uploading it."""
import argparse
import json
import os
from pathlib import Path
import struct
import zlib


def verify_png(path):
    data = path.read_bytes()
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError(f"Not a PNG: {path}")
    offset = 8
    chunks = []
    while offset < len(data):
        if offset + 12 > len(data):
            raise ValueError("Truncated PNG chunk")
        size = struct.unpack_from(">I", data, offset)[0]
        end = offset + 12 + size
        if end > len(data):
            raise ValueError("Truncated PNG payload")
        kind = data[offset + 4:offset + 8]
        payload = data[offset + 8:offset + 8 + size]
        crc = struct.unpack_from(">I", data, offset + 8 + size)[0]
        if zlib.crc32(kind + payload) != crc:
            raise ValueError("Invalid PNG checksum")
        if not chunks:
            if kind != b"IHDR" or size != 13:
                raise ValueError("Missing PNG dimensions")
            width, height = struct.unpack_from(">II", payload)
            if not (1 <= width <= 8192 and 1 <= height <= 8192):
                raise ValueError("Invalid screenshot dimensions")
        chunks.append(kind)
        offset = end
        if kind == b"IEND":
            if size or offset != len(data) or b"IDAT" not in chunks:
                raise ValueError("Invalid PNG termination")
            return
    raise ValueError("Incomplete PNG")


def verify_workflow(path, require_success=True):
    result = json.loads(path.read_text())
    if (not isinstance(result, dict) or type(result.get("success")) is not bool
            or result.get("controller_workflow") is not True or not isinstance(result.get("workload"), str)):
        raise ValueError("Invalid workflow diagnostic schema")
    if not require_success:
        return
    required = ["success", "controller_workflow", "favorite_persisted",
                "collection_restored", "cover_restored", "history_persisted",
                "private_history_excluded_from_backup"]
    if any(result.get(key) is not True for key in required):
        raise ValueError("Workflow did not complete every required controller action")
    if result.get("results") != 20 or result.get("download_bytes", 0) <= 0:
        raise ValueError("Workflow lacks real results or completed download")


def verify(path, kind):
    if kind == "png":
        verify_png(Path(path))
    elif kind == "trim":
        result = json.loads(Path(path).read_text())
        required = ["success", "fixture_only", "debug_harness", "codec_released",
                    "retained_visible_frame", "resumed_decoded_frame"]
        if (result.get("schema_version") != 1 or any(result.get(key) is not True for key in required)
                or result.get("source_sha") != os.environ["GITHUB_SHA"]
                or result.get("observed_memory_pressure_callbacks", 0) < 1
                or result.get("signal") != "adb am send-trim-memory RUNNING_CRITICAL"):
            raise ValueError("Android OS trim/resume evidence is incomplete or stale")
    else:
        verify_workflow(Path(path), require_success=False)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--single", nargs=2, metavar=("KIND", "PATH"))
    parser.add_argument("--workflow", action="store_true")
    args = parser.parse_args()
    if args.single:
        kind, path = args.single
        if kind not in {"png", "json", "trim"}:
            parser.error("Expected png, json or trim")
        verify(path, kind)
        return
    for name in ["home", "collections"]:
        verify_png(Path(f"docs/ci-screenshots/android-{name}.png"))
    if args.workflow:
        verify_workflow(Path("docs/benchmarks/android-debug-workflow.json"))
        for name in ["home", "search", "viewer"]:
            verify_png(Path(f"docs/benchmarks/screenshots/android-{name}.png"))
    print("Fresh Android evidence validated")


if __name__ == "__main__":
    main()
