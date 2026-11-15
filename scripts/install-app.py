#!/usr/bin/env python3
"""Install the built app, retaining a backup and stopping the previous copy cleanly."""

from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time


source = Path(__file__).resolve().parent.parent / "build/Vadic.app"
if not source.is_dir():
    raise SystemExit("Build the app first: make build")
installed = Path("/Applications/Vadic.app")
backup = Path.home() / "Library/Application Support/Vadic/Vadic.before-gx10.app"
if installed.exists() and not backup.exists():
    backup.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["ditto", str(installed), str(backup)], check=True)
pattern = "^" + re.escape(str(installed / "Contents/MacOS/Vadic")) + "$"
running = subprocess.run(["pgrep", "-f", pattern], capture_output=True, text=True)
for pid in running.stdout.split():
    subprocess.run(["kill", "-TERM", pid], check=True)
for _ in range(100):
    if subprocess.run(["pgrep", "-f", pattern], stdout=subprocess.DEVNULL).returncode == 1:
        break
    time.sleep(0.1)
else:
    raise SystemExit("Vadic did not stop; installation cancelled")
with tempfile.TemporaryDirectory(prefix=".vadic-", dir="/Applications") as staging:
    ready = Path(staging) / "Vadic.app"
    subprocess.run(["ditto", str(source), str(ready)], check=True)
    if installed.exists():
        shutil.rmtree(installed)
    ready.rename(installed)
subprocess.run(["open", "-a", str(installed)], check=True)
print("Vadic installed and restarted")
