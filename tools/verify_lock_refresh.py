"""Hosted refresh permits only the reviewed Engine revision and two security fixes."""
from pathlib import Path
import re
import subprocess
import tomllib

before = tomllib.loads(subprocess.check_output(["git", "show", "HEAD:rust/Cargo.lock"], text=True))
after = tomllib.loads(Path("rust/Cargo.lock").read_text())
manifest = tomllib.loads(Path("rust/Cargo.toml").read_text())
allowed = {"serde_json", "pin-project-lite", "yasomi-engine"}
old_other = [p for p in before["package"] if p["name"] not in allowed]
new_other = [p for p in after["package"] if p["name"] not in allowed]
if old_other != new_other:
    raise SystemExit("Unexpected dependency drift: inspect the resolver diff before accepting")
for name, expected in [("serde_json", "1.0.157"), ("pin-project-lite", "0.2.19")]:
    versions = [p["version"] for p in after["package"] if p["name"] == name]
    if versions != [expected]:
        raise SystemExit(f"Expected only {name}{expected}, found {versions}")
engine = manifest["dependencies"]["yasomi-engine"]
revision = engine["rev"]
if not re.fullmatch(r"[a-f0-9]{40}", revision):
    raise SystemExit("Engine must use a complete immutable revision")
expected_source = f"git+{engine['git']}?rev={revision}#{revision}"
old_engine = [p for p in before["package"] if p["name"] == "yasomi-engine"]
new_engine = [p for p in after["package"] if p["name"] == "yasomi-engine"]
if len(old_engine) != 1 or len(new_engine) != 1 or new_engine[0].get("source") != expected_source:
    raise SystemExit("Locked engine does not match the reviewed manifest revision")
expected_engine = {k: v for k, v in old_engine[0].items() if k != "source"}
if revision == "dd3ecfc06cf04bad169537f0826d68cd5ac923e3":
    expected_engine["dependencies"] = sorted(set(expected_engine["dependencies"]) | {"rustix"})
    rustix = [p for p in after["package"] if p["name"] == "rustix"]
    if len(rustix) != 1 or rustix[0]["version"] != "1.1.6":
        raise SystemExit("Reviewed Android backend requires existing rustix1.1.6 only")
if {k: v for k, v in new_engine[0].items() if k != "source"} != expected_engine:
    raise SystemExit("Engine package/dependency shape changed outside reviewed Android rustix edge")
print("Only reviewed Engine source, serde_json1.0.157 and pin-project-lite0.2.19 may differ")