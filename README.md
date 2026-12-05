# ConstantMic

A lightweight native macOS menu bar utility that keeps your **Continuity Camera iPhone microphone** permanently warm—eliminating the 2–5 second connection delay when you start dictating or join a call—while giving you back a real **microphone-in-use privacy indicator** in your menu bar.

<p align="center">
  <img src="docs/screenshots/menubar-states.png" alt="ConstantMic menu bar icon comparing idle keep-alive state vs. active orange indicator when another app uses the microphone" width="680">
</p>

<table>
  <tr>
    <td align="center"><strong>Idle — Keep-Alive Active</strong></td>
    <td align="center"><strong>In Use — Other Apps Listening</strong></td>
  </tr>
  <tr>
    <td align="center">
      <img src="docs/screenshots/popover-idle.png" alt="ConstantMic menu bar popover when idle and keeping the Continuity Camera iPhone microphone warm" width="360">
    </td>
    <td align="center">
      <img src="docs/screenshots/popover-in-use.png" alt="ConstantMic menu bar popover showing active apps using the microphone" width="360">
    </td>
  </tr>
</table>

## Why ConstantMic?

When you use your iPhone on a MagSafe stand as a Mac microphone via Continuity Camera, macOS tears down the wireless audio link as soon as no app is recording. The next time you trigger Dictation, push-to-talk, or a meeting, you have to wait seconds for the link to wake up.

Leaving **System Settings → Sound → Input** open keeps the link alive, but it's awkward and leaves macOS's built-in orange privacy dot permanently lit—making it useless for seeing when another app actually starts listening.

ConstantMic solves both problems in one tiny Swift app:

- **Zero-lag Continuity keep-alive:** Opens a silent CoreAudio HAL input stream targeted specifically at your Continuity Camera microphone (wired or wireless) so dictation and voice apps start instantly.
- **Reclaimed menu bar privacy indicator:** Because macOS's own orange dot stays lit while keep-alive is active, ConstantMic monitors CoreAudio's process list (`kAudioHardwarePropertyProcessObjectList` + `kAudioProcessPropertyIsRunningInput`), ignores its own PID, and **lights up orange only when another app is actively using a microphone**.
- **Click to inspect active apps:** Open the menu bar popover to see exactly which other apps or services (including browser helper processes resolved back to Chrome/Safari, Dictation/Siri, Zoom, System Settings, etc.) are using which microphone right now.
- **Continuity-friendly safeguards:**
  - Automatically skips Bluetooth headsets (AirPods, etc.) in default modes so music playback isn't forced into low-quality hands-free (HFP) mode.
  - Automatically pauses when your Mac locks or sleeps so it doesn't keep your iPhone awake overnight.
  - Uses gentle exponential backoff if you pick up/unlock your iPhone so it doesn't fight you or spam connection chimes.
  - One-click toggle to enable/disable keep-alive, plus optional **Launch at Login**.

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

- macOS 14.2 (Sonoma) or newer (required for CoreAudio process-level input tracking)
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

- `Sources/ConstantMicCore/` — CoreAudio HAL keep-alive engine, Continuity device selection policy, exponential reconnect backoff, and process-level microphone usage monitor.
- `Sources/ConstantMic/` — Native `NSStatusItem` + `NSPopover` menu bar controller hosting SwiftUI views, Retina colored menu bar indicator renderer, and Launch at Login integration.
- `Tests/ConstantMicCoreTests/` — Swift Testing suite covering device selection, backoff behavior, and helper-process resolution.
- `scripts/build-app.sh` & `scripts/generate-icon.swift` — Builds a signed `ConstantMic.app` bundle with a generated macOS `.icns` icon.

## License

MIT — see [LICENSE](LICENSE).
