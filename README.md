<p align="center">
  <img src="docs/icon.png" width="160" alt="Vadic icon">
</p>

<h1 align="center">Vadic</h1>

<p align="center">
  Push-to-talk dictation for macOS with GPU recognition on GX10 or your Mac.<br>
  Hold a key, speak, release: the text is typed into whatever field has focus.
</p>

<p align="center">
  <a href="https://github.com/mikhail-angelov/vadic/actions/workflows/ci.yml"><img src="https://github.com/mikhail-angelov/vadic/actions/workflows/ci.yml/badge.svg" alt="build"></a>
  <a href="https://github.com/mikhail-angelov/vadic/releases/latest"><img src="https://img.shields.io/github/v/release/mikhail-angelov/vadic" alt="latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14.2%2B-blue" alt="macOS 14.2+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-lightgrey" alt="Apple Silicon">
</p>

---

## Features

- **Your own GPU.** [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (`large-v3-turbo`) runs on your GX10 over the local network by default, with local recognition on your Mac as the fallback. **Use Local Whisper** in the menu keeps recognition entirely on the Mac.
- **Works in any app.** Text is typed as keystrokes, so it lands in browsers, chats, editors and terminals, and your clipboard stays untouched.
- **Your vocabulary.** Terms you list keep their spelling, and replacement rules fix words the model keeps getting wrong.
- **Quiet microphones are fine.** Recordings are normalized before recognition, and voice activity detection drops noise so a cough or a key click never turns into made-up text.
- **Unobtrusive.** A menu-bar icon and a small overlay at the bottom of the screen while you speak. Other apps' audio is muted while you record.

## Install

### Homebrew (recommended)

```sh
brew install --cask mikhail-angelov/tap/vadic
open -a Vadic
```

This installs `whisper-cpp` as well, puts Vadic in `/Applications` and clears the macOS quarantine flag. Homebrew can't start apps itself, so open Vadic once; from then on it starts with macOS.
Update with `brew upgrade --cask vadic`: Vadic notices the new version and restarts into it. `brew uninstall --cask vadic` removes the app; add `--zap` to delete the downloaded models, settings and history too.

### Manual download

1. Install whisper.cpp: `brew install whisper-cpp`.
2. Grab `Vadic-<version>-macos-arm64.dmg` from the [latest release](https://github.com/mikhail-angelov/vadic/releases/latest), open it and drag **Vadic** onto **Applications**.
3. Vadic isn't notarized by Apple, so macOS blocks the first launch. Remove the quarantine flag once:

   ```sh
   xattr -dr com.apple.quarantine /Applications/Vadic.app
   ```

### First launch

1. **Grant the two permissions** Vadic asks for, then restart it:
   - **Microphone**, to hear you;
   - **Accessibility**, to type the text into other apps (System Settings → Privacy & Security → Accessibility).
2. **Wait for the model.** Vadic downloads the speech model (574 MB) and the voice-activity model into `~/Library/Application Support/Vadic/Models` and checks their checksums; progress shows in the menu and the overlay. Models live outside the app, so reinstalling or upgrading never downloads them again. If [VoiceInk](https://github.com/Beingpax/VoiceInk) has already downloaded `large-v3-turbo-q5_0`, Vadic reuses it.

## Usage

For GX10 recognition, set up [the server and LAN client](docs/GX10-WHISPER.md) once.
For entirely local recognition, enable **Use Local Whisper** in the menu.

1. Put the cursor where the text should go.
2. **Hold the right Option key** and speak.
3. **Release.** The overlay shows *Transcribing…*, then the text is typed in.

Tips:

- A short accidental press, or silence, inserts nothing.
- Pressing any other key while holding the hotkey cancels the recording, so right Option still works for shortcuts.
- A recording stops by itself after 20 minutes and is transcribed as usual.
- If typing fails, the text is left on the clipboard, so nothing you said is lost.

The menu-bar icon shows the current mode and changes while Vadic is recording, transcribing, downloading or reporting an error. The menu shows the latest text and has **Annotations**, **Configuration**, **Open History** and **Quit Vadic**. **Configuration** contains the config file commands, **Use Local Whisper** and **Launch at Login**. Changes to **Use Local Whisper** apply after any current dictation finishes.

### Collect annotations

Press **Control–Shift–A** or choose **Annotations → Annotation Mode** to switch between dictation (microphone icon) and annotations (document icon). Hold the same push-to-talk key to record. Each annotation becomes a separate paragraph in the saved draft. A recording keeps the mode that was active when it started.

Press **Control–Shift–C** or choose **Annotations → Copy Annotations** to copy the draft and keep collecting. If you copy something else while Vadic is still transcribing, the newer clipboard contents take priority.

Press **Control–Shift–V** or choose **Annotations → Paste and Clear Draft** to paste the collected text into the active app. Vadic saves the whole draft in **History** before clearing it. Both commands wait for a transcription in progress. The **Annotations** menu shows the fragment count and offers **New Annotation Draft…**. The draft stays available when you switch back to dictation or restart Vadic.

Vadic starts with macOS: on its first launch it adds itself to System Settings → General → Login Items. Uncheck **Launch at Login** in its menu, or switch it off in System Settings, and it stays off. Install Vadic in `/Applications` before the first launch (Homebrew does), so the login item points at its final location.

## Configuration

Settings live in `~/Library/Application Support/Vadic/config.json`, created on first launch. Edit it, then choose **Reload Config** in the menu. Keys you leave out fall back to their defaults.

| Key | Default | Meaning |
|---|---|---|
| `hotkey` | `rightOption` | `rightOption`, `rightCommand`, `rightControl` or `fn` |
| `language` | `ru` | Spoken language |
| `stylePrompt` | a Russian greeting | A sentence in the spoken language that primes punctuation and capitals |
| `vocabulary` | sample terms | Terms that keep their spelling; Whisper gets `stylePrompt` + vocabulary as its prompt |
| `replacements` | sample rules | `[{"from": ["kew drant"], "to": "Qdrant"}]`, applied after recognition: case-insensitive, whole words, space and hyphen interchangeable |
| `insertMode` | `type` | `type` (keystrokes, clipboard untouched), `paste` (Cmd+V, clipboard restored) or `clipboard` (only copy) |
| `appendSpace` | `true` | Add a space after the text so consecutive dictations don't run together |
| `pressReturn` | `false` | Press Return after inserting, to send a chat message |
| `overlay` | `true` | Floating indicator at the bottom of the screen |
| `muteWhileRecording` | `true` | Mute system output while recording |
| `maxRecordingMinutes` | `20` | A recording stops and is transcribed after this long |
| `keepAudio` | `true` | Keep the audio of each dictation in the history |
| `audioRetentionDays` | `1` | Delete audio older than this; `0` keeps it forever |
| `historyRetentionDays` | `30` | Delete history entries older than this; `0` keeps them forever |
| `engine.modelPath` | `Models/ggml-large-v3-turbo-q5_0.bin` | Whisper model |
| `engine.vadModelPath` | `Models/ggml-silero-v5.1.2.bin` | Voice-activity model; `null` turns VAD off |
| `engine.serverURL` | from private `.env` at install/build time | Direct GX10 LAN endpoint |
| `engine.startServer` | `false` | Start a local server; the menu sets this to `true` and the URL to `http://127.0.0.1:8178` in local mode |
| `engine.gigaAMFallback` | unset | Use local GigaAM v3 E2E CTC for Russian dictation when the server is unavailable |

Set up the GX10 service and LAN client using [these instructions](docs/GX10-WHISPER.md).
Existing configurations keep their saved values; the client setup selects the server without changing your vocabulary or other preferences.
When the remote server is unreachable or busy with Studio work, Vadic uses the configured local fallback. Once the transcript is saved, the popover shows a red server warning and a green confirmation with the local engine's name. The default is `whisper-cli`. To use GigaAM, set `engine.gigaAMFallback` to an object with `pythonBinary` (a Python executable with `onnx-asr` and `silero-vad`) and `modelDirectory` (the local GigaAM v3 E2E CTC ONNX model directory).
Switching off **Use Local Whisper** restores the configured LAN address; custom server addresses can be entered in the config.
Click the most recent dictation in the menu to copy its full text.

## Files

Everything is under `~/Library/Application Support/Vadic/`:

- `config.json`: settings;
- `annotations.json`: the current annotation draft;
- `History/<timestamp>/`: saved dictations and pasted annotation drafts, with `audio.wav` when retained;
- `Models/`: downloaded models;
- `whisper-server.log`: speech-server log.

## Build from source

Requires Xcode 26 (Swift 6.2) and `brew install whisper-cpp`.

Copy `.env.example` to `.env` and set the SSH host/user/port, server port and
deployment directory. `.env` is ignored by Git and is not included in the Docker image.

```sh
make install               # GX10 Docker server over SSH + LAN configuration + Mac app
make deploy                # update an already installed GX10 Docker server over SSH
make install-app           # only build/install/restart the Mac app
make load                  # load the GPU service over SSH
make unload                # unload it and release GPU memory
make status                # remote Docker status
```

All connection settings live in the private `.env`; the client installer and app
build take the LAN endpoint from it, and Compose reads the deployed copy.
Use `make build` for just `build/Vadic.app`, or `make help` for all targets.
SSH is used only for administration commands. Vadic connects directly over HTTP
and needs no SSH key, passphrase, Keychain entry or background tunnel.
A bundle built without deployment configuration uses the local engine by default.

Ad-hoc builds pin the code signature's designated requirement to the bundle id, so macOS keeps the permissions across rebuilds. Set `SIGN_IDENTITY=<certificate>` to sign with a real certificate.

Tests:

```sh
swift test                  # unit tests
VADIC_IT=1 swift test       # plus tests against a real whisper-server and HuggingFace
```

`scripts/make-icon.sh` regenerates the app icon. Design notes and measurements are in [`docs/SPEC.md`](docs/SPEC.md); the planned meeting recorder is in [`docs/SPEC-meetings.md`](docs/SPEC-meetings.md).

## Releases

CI runs on every push to `master`. Pushing a `v*` tag builds the app and publishes a GitHub Release with a DMG, a zip and their SHA-256 (`scripts/package.sh` does the packaging):

```sh
git tag v0.1.0 && git push origin v0.1.0
```

## See also

[Beseda](https://github.com/mikhail-angelov/beseda) is built on the same local speech stack: talk to a coding agent by voice in the terminal, with on-device recognition (whisper.cpp or GigaAM) and speech synthesis (Silero). Vadic turns your voice into text in any app; Beseda turns it into a conversation.

## License

[MIT](LICENSE)
