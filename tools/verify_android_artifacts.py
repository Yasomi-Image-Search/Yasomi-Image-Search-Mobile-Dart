"""Reject Android packages missing any advertised Rust bridge architecture."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile

ABIS = ("armeabi-v7a", "arm64-v8a", "x86_64")
ELF = {"armeabi-v7a": (1, 40), "arm64-v8a": (2, 183), "x86_64": (2, 62)}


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
        reported = {name.split("/")[len(prefix.split("/"))]
                    for name in archive.namelist()
                    if name.startswith(prefix + "/") and name.endswith(".so")}
        if reported != set(expected):
            raise ValueError(f"Expected ABIs {list(expected)}, found {sorted(reported)}")
        for abi in expected:
            libraries = {}
            for library in ("libyasomi_native.so", "libflutter.so", "libapp.so"):
                name = f"{prefix}/{abi}/{library}"
                info = archive.getinfo(name)  # Missing entries must fail the build.
                if info.file_size < 1024:
                    raise ValueError(f"Invalid native library: {name}")
                with archive.open(name) as stream:
                    header = stream.read(20)
                    expected_class, expected_machine = ELF[abi]
                    if (header[:4] != b"\x7fELF" or header[4] != expected_class or
                            header[5] != 1 or int.from_bytes(header[18:20], "little") != expected_machine):
                        raise ValueError(f"Wrong ELF architecture: {name}")
                    stream.seek(0)
                    libraries[library] = {"bytes": info.file_size, "sha256": digest(stream)}
            native[abi] = libraries
    with path.open("rb") as stream:
        checksum = digest(stream)
    return {"file": path.name, "bytes": path.stat().st_size,
            "sha256": checksum, "native": native}


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit("Pass actual APK/AAB paths to verify")
    print(json.dumps([verify(name) for name in sys.argv[1:]], indent=2))
