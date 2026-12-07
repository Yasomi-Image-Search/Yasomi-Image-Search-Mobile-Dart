"""Hosted lock refresh must not cause unrelated package drift."""
from pathlib import Path
import subprocess
import tomllib

before = tomllib.loads(subprocess.check_output(["git", "show", "HEAD:rust/Cargo.lock"], text=True))
after = tomllib.loads(Path("rust/Cargo.lock").read_text())
old_other = [p for p in before["package"] if p["name"] != "serde_json"]
new_other = [p for p in after["package"] if p["name"] != "serde_json"]
if old_other != new_other:
    raise SystemExit("Unexpected dependency drift: inspect the resolver diff before accepting")
versions = [p["version"] for p in after["package"] if p["name"] == "serde_json"]
if versions != ["1.0.157"]:
    raise SystemExit(f"Expected only patched serde_json1.0.157, found {versions}")
print("Patched serde_json1.0.157; all other locked packages unchanged")