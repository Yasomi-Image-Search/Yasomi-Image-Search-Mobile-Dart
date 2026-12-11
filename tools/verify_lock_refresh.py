"""Hosted curation: only reviewed Engine source and Serde 230 version/checksum triplet."""
from pathlib import Path
import json
import re
import subprocess
import tomllib
from urllib.request import Request, urlopen

before_text = subprocess.check_output(["git", "show", "HEAD:rust/Cargo.lock"], text=True)
after_text = Path("rust/Cargo.lock").read_text()
if before_text.split("[[package]]", 1)[0] != after_text.split("[[package]]", 1)[0]:
    raise SystemExit("Lock header changed outside the reviewed curation")
before = tomllib.loads(before_text)
after = tomllib.loads(after_text)
manifest = tomllib.loads(Path("rust/Cargo.toml").read_text())
triplet = {"serde", "serde_core", "serde_derive"}
allowed = triplet | {"yasomi-engine"}
old_other = [p for p in before["package"] if p["name"] not in allowed]
new_other = [p for p in after["package"] if p["name"] not in allowed]
if old_other != new_other:
    old = {(p["name"], p["version"]): p for p in old_other}
    new = {(p["name"], p["version"]): p for p in new_other}
    changed = sorted(key for key in old.keys() | new.keys() if old.get(key) != new.get(key))
    raise SystemExit(f"Unexpected package/edge drift; review exact resolver diff: {changed}")
for name, expected in [("serde_json", "1.0.157"), ("pin-project-lite", "0.2.19")]:
    if [p["version"] for p in after["package"] if p["name"] == name] != [expected]:
        raise SystemExit(f"Expected only {name} {expected}")
if manifest["dependencies"]["serde"]["version"] != "1.0.230":
    raise SystemExit("Wrapper must declare the reviewed Serde minimum 1.0.230")
provenance = []
for name in sorted(triplet):
    old_rows = [p for p in before["package"] if p["name"] == name]
    new_rows = [p for p in after["package"] if p["name"] == name]
    if len(old_rows) != 1 or len(new_rows) != 1 or new_rows[0]["version"] != "1.0.230":
        raise SystemExit(f"Expected exactly one {name} 1.0.230")
    old, new = old_rows[0], new_rows[0]
    if {k: v for k, v in old.items() if k not in {"version", "checksum"}} != {k: v for k, v in new.items() if k not in {"version", "checksum"}}:
        raise SystemExit(f"{name} dependency/source/identity drift outside version/checksum")
    url = f"https://crates.io/api/v1/crates/{name}/1.0.230"
    request = Request(url, headers={"User-Agent": "Yasomi reviewed dependency metadata verification"})
    with urlopen(request, timeout=30) as response:
        version = json.load(response)["version"]
    if version["num"] != "1.0.230" or version["yanked"] or new.get("checksum") != version["checksum"]:
        raise SystemExit(f"{name} checksum/version/yank status does not match canonical metadata")
    provenance.append({"crate": name, "version": version["num"], "checksum": version["checksum"], "yanked": version["yanked"], "metadata_url": url})
engine = manifest["dependencies"]["yasomi-engine"]
revision = engine["rev"]
if engine["git"] != "https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Engine.git" or not re.fullmatch(r"[a-f0-9]{40}", revision):
    raise SystemExit("Engine must use the reviewed organization repository and complete immutable revision")
old_rows = [p for p in before["package"] if p["name"] == "yasomi-engine"]
new_rows = [p for p in after["package"] if p["name"] == "yasomi-engine"]
expected_source = f"git+{engine['git']}?rev={revision}#{revision}"
if len(old_rows) != 1 or len(new_rows) != 1 or new_rows[0].get("source") != expected_source:
    raise SystemExit("Locked engine does not match the reviewed manifest")
if {k: v for k, v in old_rows[0].items() if k != "source"} != {k: v for k, v in new_rows[0].items() if k != "source"}:
    raise SystemExit("Engine package/dependency shape changed outside source revision")
Path("serde-curation.json").write_text(json.dumps(provenance, indent=2) + "\n")
print("Only reviewed Engine source and Serde/core/derive 230 version/checksum triplet changed")
