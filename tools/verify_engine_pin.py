"""Hosted guard: Engine source-only refresh; every other locked field is fixed."""
import json
from pathlib import Path
import subprocess
import tomllib

revision = "9d92e29c1461a6cf3254f953d561182948201020"
repository = "https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Engine.git"
before_text = subprocess.check_output(["git", "show", "HEAD:rust/Cargo.lock"], text=True)
after_text = Path("rust/Cargo.lock").read_text()
before = tomllib.loads(before_text)
after = tomllib.loads(after_text)
manifest = tomllib.loads(Path("rust/Cargo.toml").read_text())
if manifest["dependencies"]["yasomi-engine"] != {"git": repository, "rev": revision}:
    raise SystemExit("Engine manifest differs from the exact qualified source")
if before_text.split("[[package]]", 1)[0] != after_text.split("[[package]]", 1)[0]:
    raise SystemExit("Unexpected lock header change")
old_rows = [p for p in before["package"] if p["name"] == "yasomi-engine"]
new_rows = [p for p in after["package"] if p["name"] == "yasomi-engine"]
if len(old_rows) != 1 or len(new_rows) != 1:
    raise SystemExit("Expected one exact Engine package")
expected = f"git+{repository}?rev={revision}#{revision}"
if new_rows[0].get("source") != expected:
    raise SystemExit("Engine lock source does not match the reviewed pin")
new_rows[0]["source"] = old_rows[0]["source"]
if before != after:
    raise SystemExit("Rejected dependency/version/checksum/edge drift outside Engine source")
Path("engine-curation.json").write_text(json.dumps({
    "old_source": old_rows[0]["source"], "new_source": expected,
    "package_count": len(before["package"]), "scope": "Engine source only",
}, indent=2) + "\n")
print("Only the qualified Engine source revision changed")
