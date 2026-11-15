# GX10 Whisper server

Vadic connects directly to the LAN host and port configured in the private `.env`.
There is no SSH tunnel, API password or Keychain dependency during app startup
or dictation. SSH is used only by installation and administration commands.

**Use Local Whisper** in the menu selects the local Metal server at
`http://127.0.0.1:8178`. Switching back restores the configured LAN address. Changes
apply after an active dictation finishes and are saved. If the LAN server is
unavailable, the existing local CLI fallback remains available; its first model
load adds latency. The local model and VAD are retained for this fallback.

## Install and deploy

From the Mac repository:

Copy `.env.example` to `.env` and fill in your private connection details first.
The file is ignored by Git. `GX10_HOST` is the SSH/LAN server address,
`GX10_PORT` is its Whisper HTTP port, `GX10_USER` and `GX10_SSH_PORT` configure
SSH administration, and `GX10_DIR` selects the remote deployment directory.

```sh
make install          # install Docker server over SSH, configure LAN, install Mac app
make deploy           # update the existing Docker server over SSH
make install-client   # configure LAN and remove the old Vadic SSH tunnel
make install-app      # build, install and restart only the Mac app
make status
make logs
make unload           # stop the container and free model memory
make load             # resume, subject to Studio's admission guard
```

Connection values have no personal defaults in the source tree. Make copies
the private `.env` to the deployment directory for Compose; Docker excludes it
from the image. Normal SSH configuration applies
to administration commands; no SSH keys or Keychain entries are created or changed.
`make install-client` preserves other preferences and removes the previously
installed `dev.vadic.gx10-tunnel` launch agent. Existing personal keys and Keychain
items remain untouched. The `ssh-keychain` Make target has been removed.

`make install-server` builds the pinned source, validates the model hashes and
starts the Docker Compose service. `make deploy` preserves the remote models,
runtime and source cache and updates the service recipes. Models are mounted
read-only outside the image; uploads use a bounded temporary filesystem.

## Direct LAN binding

Compose requires `GX10_HOST` and `GX10_PORT` from `.env` and passes them as
`VADIC_BIND_HOST` and `VADIC_BIND_PORT`. Whisper binds directly to that address
and port, with no
proxy. Host networking lets the existing guard reach Studio at `127.0.0.1:7870`;
Compose port mappings are not used in host-network mode.

Binding to a LAN address is not a source-CIDR allowlist. Compose itself does not
filter clients to a source subnet. No new firewall rules have been installed; if
other networks can route to the chosen address, a host/router firewall rule is
needed to exclude them. This deployment uses the trusted-LAN model requested.

The app includes a macOS local-network usage description; macOS may ask to allow
Vadic to connect to local devices. Health is available directly:

```sh
set -a
. ./.env
set +a
curl --noproxy '*' --fail "http://$GX10_HOST:$GX10_PORT/health"
```

## GPU lifecycle

One container holds the CPU guard and the CUDA engine. The guard checks Studio's
queue, memory and temperature once per second, with bounded HTTP calls. It
unloads Whisper while Studio has queued/running jobs, headroom is below 2 GiB,
GPU temperature exceeds 70°C, a thermal zone reaches Studio's refusal threshold,
or the Studio API is unavailable. Polling can briefly overlap a newly submitted
job until the next check. The model returns when the gate clears; Vadic uses its
local fallback while the server is paused. Studio and its watchdog are unchanged.

`make unload` deliberately stops the container and keeps it stopped. `make load`
resumes it. `unless-stopped` restores it after a host/Docker restart while
respecting deliberate stops. Health is intentionally unavailable while the guard
holds the model unloaded; health-check failure alone does not restart Docker.

## Pinned ingredients

- whisper.cpp `5922450fbce1ed9d1648babd0d5ac4520055b436` (1.9.5-dev, MIT),
  [upstream](https://github.com/ggml-org/whisper.cpp/tree/5922450fbce1ed9d1648babd0d5ac4520055b436).
- NVIDIA CUDA 13.0.0 Ubuntu 24.04 runtime image, digest
  `sha256:95318efecfd68ab3d109da5277863257b06137c84f34a87f38de970d5cd035d3`.
  ARM64 / GB10, compute capability 12.1; host driver 580.178.04.
- Whisper large-v3-turbo-q5_0 (MIT), SHA-256
  `394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2`.
- Silero VAD v5.1.2 (MIT), SHA-256
  `29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf`.

Download URLs and checks are in `deploy/gx10/install.sh`. No custom model nodes
are used. Recognition results are saved by Vadic's existing history.

## Earlier measurements

The [initial comparison](ASR-GPU-EVALUATION.md) used SSH for benchmarking before
the switch to direct LAN. It measured 0.396 s for the persistent server on the
vocabulary fixture. The app build and all 30 tests passed before this LAN change.

After loading, nvidia-smi attributed 951 MiB to Whisper and Docker reported
196.4 MiB. These are different views of GB10 shared memory and are not added.
Host MemAvailable was about 119,380 MiB loaded and 120,558 MiB after stopping,
roughly 1.2 GiB recovered. These snapshots are not worst-case long-recording peaks.
Backups remain in `~/Library/Application Support/Vadic/`; LAN configuration saves
`config.before-lan.json`. No Git commit is created by these commands.

## LAN migration verified

`make install` completed, installed Vadic was restarted, and all 30 tests passed
with `VADIC_IT=1 swift test`. The old Vadic tunnel launch agent and forwarding
port were removed. The server listener uses the private `.env` values; a direct LAN
request transcribed the vocabulary fixture in 0.470 s with the expected terms.
Shell HTTP proxy variables can affect diagnostic tools, so use `curl --noproxy
'*'` when checking this LAN endpoint. macOS already excludes the local subnet
from its system proxy on this machine. No personal SSH keys or saved passphrases
were changed, and no proxy container is installed.
