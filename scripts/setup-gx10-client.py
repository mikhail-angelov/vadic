#!/usr/bin/env python3
"""Select the GX10 LAN endpoint and remove the previously installed SSH tunnel."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


if len(sys.argv) != 3:
    raise SystemExit("Usage: setup-gx10-client.py HOST PORT (normally provided by make install-client from .env)")
host, port = sys.argv[1:]
support = Path.home() / "Library/Application Support/Vadic"
support.mkdir(parents=True, exist_ok=True)
config = support / "config.json"
data = json.loads(config.read_text()) if config.exists() else {}
if config.exists() and not (support / "config.before-lan.json").exists():
    shutil.copy2(config, support / "config.before-lan.json")

label = "dev.vadic.gx10-tunnel"
service = f"gui/{os.getuid()}/{label}"
if subprocess.run(["launchctl", "print", service], stdout=subprocess.DEVNULL,
                  stderr=subprocess.DEVNULL).returncode == 0:
    subprocess.run(["launchctl", "bootout", service], check=True)
(Path.home() / "Library/LaunchAgents" / (label + ".plist")).unlink(missing_ok=True)
(support / "gx10-tunnel.log").unlink(missing_ok=True)

endpoint = f"http://{host}:{port}"
data.setdefault("engine", {}).update(serverURL=endpoint, remoteServerURL=endpoint, startServer=False)
temporary = support / "config.lan.tmp"
temporary.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
temporary.replace(config)
print("GX10 LAN endpoint selected; old Vadic SSH tunnel removed. Reload Config in Vadic.")
