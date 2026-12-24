# ConstantMic

A lightweight native macOS menu bar utility that keeps your **Continuity Camera iPhone microphone** permanently warm—eliminating the 2–5 second connection delay when you start dictating or join a call.

<p align="center">
  <img src="docs/screenshots/menubar-states.png" alt="ConstantMic menu bar icon when ConstantMic is on and when it is off or paused" width="680">
</p>

<p align="center">
  <img src="docs/screenshots/popover-idle.png" alt="ConstantMic menu bar popover while keeping the Continuity Camera iPhone microphone ready" width="360">
</p>

## Why ConstantMic?

When you use your iPhone on a MagSafe stand as a Mac microphone via Continuity Camera, macOS tears down the wireless audio link as soon as no app is recording. The next time you trigger Dictation, push-to-talk, or a meeting, you have to wait seconds for the link to wake up.

Leaving **System Settings → Sound → Input** open keeps the link alive, but it's awkward.

ConstantMic does the same in one tiny Swift app, without an open settings window. macOS shows its orange privacy dot while the mic is kept ready.

- **Zero-lag Continuity keep-alive:** Opens a silent CoreAudio HAL input stream targeted specifically at your Continuity Camera microphone (wired or wireless) so dictation and voice apps start instantly.
- **Set the system default mic:** Choose the microphone macOS uses, or make the mic that ConstantMic keeps ready the default with one click.
- **On or off at a glance:** The menu bar icon is filled while the mic is kept ready, an outline while waiting for it, and crossed out when ConstantMic is off or paused.
- **Only while set as system default:** Optionally keep the mic ready only while macOS uses it. ConstantMic resumes on its own when it becomes the default again.
- **Right-click to quit:** Right-click the menu bar icon and choose **Quit ConstantMic**.
- **Continuity-friendly safeguards:**
  - Automatically skips Bluetooth headsets (AirPods, etc.) in default modes so music playback isn't forced into low-quality hands-free (HFP) mode.
  - Automatically pauses when your Mac locks or sleeps so it doesn't keep your iPhone awake overnight.
  - Uses gentle exponential backoff if you pick up/unlock your iPhone so it doesn't fight you or spam connection chimes.
  - A switch to turn keep-alive off until the next launch, plus optional **Open at login**.

## Privacy & Audibility Guarantee

ConstantMic **never reads, copies, buffers, analyzes, records, or transmits any audio**. Its CoreAudio IO callback in [`Sources/ConstantMicCore/MicKeepAliveEngine.swift`](Sources/ConstantMicCore/MicKeepAliveEngine.swift) is literally a one-line no-op:

```swift
private func noOpAudioIOProc(
    _ inDevice: AudioObjectID,
    _ inNow: UnsafePointer<AudioTimeStamp>,
    _ inInputData: UnsafePointer<AudioBufferList>,
    _ inInputTime: UnsafePointer<AudioTimeStamp>,
    _ outOutputData: UnsafeMutablePointer<AudioBufferList>,
    _ inOutputTime: UnsafePointer<AudioTimeStamp>,
    _ inClientData: UnsafeMutableRawPointer?
) -> OSStatus {
    noErr
}
```

It has zero third-party dependencies and makes zero network connections.

## Requirements

- macOS 14.2 (Sonoma) or newer
- Swift 6 / Xcode Command Line Tools *(only if building from source)*

## Installation

### Option 1: Download Prebuilt App (Universal macOS)

1. Download the latest `ConstantMic-v*-macos-universal.zip` from [**GitHub Releases**](https://github.com/Johann-Goetzel/ConstantMic/releases/latest).
2. Unzip and move **`ConstantMic.app`** to **`/Applications`**.
3. **First launch (macOS Gatekeeper):** Because ConstantMic is an independent open-source app signed ad-hoc rather than notarized through a paid Apple Developer account, macOS will block the first launch of a downloaded `.zip`:
   - Try opening `ConstantMic.app` once, then open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**; *or*
   - Run `xattr -cr /Applications/ConstantMic.app` in Terminal before opening.

### Option 2: Build from Source (No Gatekeeper Prompt)

Building locally takes ~10 seconds and never triggers macOS quarantine:

```bash
# Run unit tests
make test

# Build release app bundle at build/ConstantMic.app
make app

# Build and install into /Applications/ConstantMic.app
make install

# Launch the built app
open build/ConstantMic.app
```

### Optional: Consistent Local Code Signing

By default, `scripts/build-app.sh` uses ad-hoc code signing (`-`). If you rebuild frequently and want macOS to remember your Microphone permission across rebuilds, copy `.env.local.example` to `.env.local` (gitignored) and set `SIGN_IDENTITY` to a local code-signing certificate or your Apple Development certificate:

```bash
cp .env.local.example .env.local
# Edit .env.local to set SIGN_IDENTITY and/or BUNDLE_ID
```

## Project Structure

- `Sources/ConstantMicCore/` — CoreAudio HAL keep-alive engine, Continuity device selection policy, and exponential reconnect backoff.
- `Sources/ConstantMic/` — Native `NSStatusItem` + `NSPopover` menu bar controller hosting SwiftUI views, menu bar icon renderer, and Launch at Login integration.
- `Tests/ConstantMicCoreTests/` — Swift Testing suite covering device selection, the system default, and backoff behavior.
- `scripts/build-app.sh` & `scripts/generate-icon.swift` — Builds a signed `ConstantMic.app` bundle with a generated macOS `.icns` icon.

## License

MIT — see [LICENSE](LICENSE).
