"""Backport the iOS open_files guard to the pinned sysinfo 0.36.1.
Only patch a local copy of the exact Cargo dependency, preserving its license.
"""
import json
from pathlib import Path
import shutil
import subprocess

root = Path(__file__).resolve().parent
metadata = json.loads(subprocess.check_output(
    ["cargo", "+stable", "metadata", "--locked", "--format-version", "1",
     "--filter-platform", "aarch64-apple-ios"], cwd=root, text=True))
matches = [p for p in metadata["packages"]
           if p["name"] == "sysinfo" and p["version"] == "0.36.1"
           and p["source"] and p["source"].startswith("registry+")]
if len(matches) != 1:
    raise SystemExit("Expected exactly one registry sysinfo 0.36.1")
source = Path(matches[0]["manifest_path"]).parent
target = root / "target" / "patched-deps" / "sysinfo-0.36.1"
if target.exists():
    shutil.rmtree(target)
shutil.copytree(source, target)
path = target / "src/unix/apple/process.rs"
text = path.read_text()
anchor = "    pub(crate) fn open_files(&self) -> Option<usize> {"
if text.count(anchor) != 1 or "libc::proc_pidinfo" not in text:
    raise SystemExit("Unexpected sysinfo source; refusing patch")
text = text.replace(anchor, """    #[cfg(target_os = "ios")]
    pub(crate) fn open_files(&self) -> Option<usize> {
        None
    }

    #[cfg(not(target_os = "ios"))]
""" + anchor)
path.write_text(text)
config = root / ".cargo" / "config.toml"
config.parent.mkdir(exist_ok=True)
if config.exists():
    raise SystemExit("Unexpected existing Cargo config; refusing overwrite")
config.write_text("[patch.crates-io]\nsysinfo = { path = " + json.dumps(str(target)) + " }\n")
print("Applied iOS-only sysinfo open_files guard; no private iOS APIs used.")
