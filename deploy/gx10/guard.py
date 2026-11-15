"""Keep the dictation GPU free whenever Studio has work or insufficient headroom."""

import json
import os
import signal
import subprocess
import threading
import urllib.request


STUDIO = "http://127.0.0.1:7870"
STOP = threading.Event()


def admission():
    def read(route):
        with urllib.request.urlopen(STUDIO + route, timeout=1) as reply:
            return json.load(reply)

    try:
        jobs = read("/api/jobs")
        if not isinstance(jobs, list):
            return False, "Studio returned an unknown queue format"
        if any(job.get("status") not in {"done", "failed", "cancelled"} for job in jobs):
            return False, "Studio has queued or active work"
        memory = read("/api/memory")
        if memory["headroom_mb"] < 2048:
            return False, "less than 2 GiB above Studio's memory floor"
        thermal = memory["thermal"]
        if (thermal.get("gpu_c") or 0) > 70 or (thermal.get("zone_c") or 0) >= thermal["refuse_c"]:
            return False, "waiting for Studio's thermal gate"
        return True, "Studio idle, memory and temperature allow dictation"
    except (OSError, ValueError, KeyError, TypeError) as error:
        return False, "Studio unavailable: " + str(error)


def unload(child):
    if child is not None and child.poll() is None:
        child.terminate()
        try:
            child.wait(timeout=1)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()


def main():
    command = [
        "/opt/whisper/whisper-server",
        "-m", "/models/ggml-large-v3-turbo-q5_0.bin",
        "--host", os.environ["VADIC_BIND_HOST"], "--port", os.environ["VADIC_BIND_PORT"],
        "--vad", "-vm", "/models/ggml-silero-v5.1.2.bin",
    ]
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda *_: STOP.set())
    child = None
    previous = None
    try:
        while not STOP.is_set():
            allowed, reason = admission()
            if reason != previous:
                print(reason, flush=True)
                previous = reason
            if allowed:
                if child is None:
                    child = subprocess.Popen(command)
                elif child.poll() is not None:
                    raise RuntimeError("whisper-server exited: " + str(child.returncode))
            else:
                unload(child)
                child = None
            STOP.wait(1)
    finally:
        unload(child)


if __name__ == "__main__":
    main()
