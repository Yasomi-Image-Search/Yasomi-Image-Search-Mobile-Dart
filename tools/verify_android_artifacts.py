"""Reject Android packages missing any advertised Rust bridge architecture."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile

ABIS = ("armeabi-v7a", "arm64-v8a", "x86_64")


def digest(stream):
    value = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        value.update(chunk)
    return value.hexdigest()


def verify(filename):
    path = Path(filename)
    selected = [abi for abi in ABIS if f"-{abi}-" in path.name]
    expected = selected or ABIS
    prefix = "base/lib" if path.suffix == ".aab" else "lib"
    native = {}
    with zipfile.ZipFile(path) as archive:
        for abi in expected:
            name = f"{prefix}/{abi}/libyasomi_native.so"
            info = archive.getinfo(name)  # Missing entries must fail the build.
            if info.file_size < 1024:
                raise ValueError(f"Invalid native library: {name}")
            with archive.open(name) as stream:
                native[abi] = {"bytes": info.file_size, "sha256": digest(stream)}
    with path.open("rb") as stream:
        checksum = digest(stream)
    return {"file": path.name, "bytes": path.stat().st_size,
            "sha256": checksum, "native": native}


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit("Pass actual APK/AAB paths to verify")
    print(json.dumps([verify(name) for name in sys.argv[1:]], indent=2))
