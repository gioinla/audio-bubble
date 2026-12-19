# Audio Bubble by Gio

### Sculptasonic Free Toys · 1.0.4 developer preview

A tiny floating audio panel for Mac musicians and builders. See which mic and speakers the Mac is using, switch devices, adjust supported output volume, and keep an optional mic meter in view while making music or prompting by voice.

Part of **Sculptasonic Free Toys**: free, open-source tools for making things. MIT licensed, from Gio / Giosound and Audio Bubble contributors.

**Show Gio what you make.** Share a music link, a screenshot of your setup, or an improvement in [the repository’s issues](https://github.com/gioinla/audio-bubble/issues). Please leave out private information and device serial numbers.

![The actual Audio Bubble interface, with generic device names and a synthetic meter level](assets/Audio-Bubble-UI.png)

*The real compact UI, rendered with generic device names and a synthetic level. No microphone was used to make this image.*

## What you can try today

This is a **source-only developer preview** for people comfortable building a small Swift Mac app. There is **no signed or notarized consumer download yet**. The first acceptance target is the Mac's built-in microphone and speakers, checked on one Mac. Other available devices appear in the same selectors; broad hardware compatibility remains unverified. **DJI Bluetooth acceptance is partial:** a connection delivered silent buffers and tolerated one output-only switch without a restart, but disconnected before the full test could finish. The microphone's battery was subsequently reported depleted. See [DJI_ROUTING_FIX.md](DJI_ROUTING_FIX.md) for the precise observations. Version 1.0.4 replaces the earlier 1.0.1 source preview.

Build locally with Apple's Command Line Tools or Xcode:

```sh
./test.sh
./build.sh
```

Your build appears at `dist/Audio Bubble.app`. The build script does not install it, change audio devices, or stop your current app. Back up an existing copy before choosing to replace it. Local builds use ad hoc signing; microphone permission may need to be granted again after rebuilding.

The current target is **Apple silicon, macOS 14 or later**. Runtime smoke checks were performed only on macOS 27.2.1. Earlier macOS versions and Intel Macs have not been runtime-tested. See [TESTING.md](TESTING.md) for the precise coverage and remaining hardware checks.

## A quick look

![Simulated meter animation using the real UI and synthetic levels](assets/Audio-Bubble-Simulated-Meter.gif)

*Simulated demo, no audio: the real meter UI is animated using synthetic levels. This does not demonstrate a live microphone or successful device-route recovery.*

## Support and contributions

This is an experimental community preview, provided as-is. There is no promised response time, holiday support coverage, hardware certification, or maintenance schedule. If you choose to test or contribute, include your macOS version, device model and reproduction steps; omit recordings, account details and device serial numbers. Keep a working audio setup available while testing.

## Use

- Click an input or output name to select a device for the Mac.
- Drag the green output bar to adjust volume when the device supports it. A dim bar means use the device's own controls.
- Click the orange microphone icon to turn the meter on or off. Microphone permission is requested only when you enable the meter. The meter starts off on first use.
- Drag the top grab bar to move the panel. Click × to quit. Its position and meter preference are saved locally. If an external screen disappears, the panel returns to a visible screen.
- Right-click the panel for Open at Login, Sound Settings, Audio MIDI Setup, and Quit.
- If a control fails, an orange message appears on the panel; click it to dismiss.

The microphone meter is input monitoring only. It never plays the microphone through your speakers. Meter off closes Audio Bubble's input stream. It does not mute your microphone for another app. A silent meter can be normal: silence does not trigger a restart.

## Routing and other apps

Device choices change the macOS defaults. Choosing an output also moves system alerts to that output, matching the original app behavior. Apps that follow those defaults can change with them. DAWs, browser recording sessions, and standalone tools may keep their own selected device: choose their routing inside those apps. Audio Bubble does not change a DAW's session, sample rate, channel mapping, buffer size, or per-app route.

Audio Bubble is a remote for the current system choices. Only an explicit device selection writes an input/output choice, once. It saves no preferred device and never keeps reapplying a previous route. A disappeared or replaced device is rejected, including when a stale menu item has the same numeric ID as a different device. The panel reflects the actual system defaults afterward. It cannot prevent macOS, a driver, or another app from changing them.

Enabling any microphone client can make Bluetooth audio use its call profile, depending on the device and OS. Audio Bubble does not control Bluetooth profiles. The meter follows the current default input; it never picks a substitute. Capture uses an input-only AudioQueue. Output-only changes refresh the controls without restarting capture. Missing callbacks or changed input formats trigger bounded recovery. After three starts without sustained stability, that input enters a cooldown of at least a minute, then gets one automatic probe at a time. A different current input has separate recovery history; a global limit prevents changing device identities from causing a restart storm. A minute of healthy buffers restores normal recovery. Turning the meter off cancels all capture and retries. Silence with arriving buffers does not trigger recovery.

Device capabilities are read from Core Audio as the setup changes; the app does not scan plug-ins or learn routes from microphone content. Recovery history stays in memory and never becomes a saved device preference. The translucent panel remains usable while a device waits to recover.

## Build and test

Requirements: macOS, Apple Command Line Tools or Xcode with a Swift compiler supporting Swift 5 mode, and the macOS SDK. No packages, downloads, or third-party libraries are needed. The release was built with Apple Swift 6.4.4.

```sh
./test.sh
./build.sh
```

The build is staged at `dist/Audio Bubble.app`. It does not install, stop another app, alter devices, request microphone access, or modify preferences. Builds are ad hoc signed for local development. The local candidate is **arm64 / Apple silicon**, with deployment target **macOS 14.0**. It was run only on one Apple silicon Mac on macOS 27.2.1; earlier macOS versions have not been runtime-tested. The script accepts `ARCH=x86_64` for development, but no Intel binary is distributed or certified here.

Tests use fake control writes, a simulated clock/engine lifecycle, and generated PCM buffers. They do not open a microphone, save voice audio, or change devices. See [TESTING.md](TESTING.md) for coverage and the real-hardware matrix still required.

Optional read-only checks of a local development build:

```sh
open -n -W 'dist/Audio Bubble.app' --args --read-only-smoke
open -n -W 'dist/Audio Bubble.app' --args --permission-status
```

The first polls device information for eight seconds with capture disabled. The second reads authorization only and exits (0 = undecided, 1 = restricted, 2 = denied, 3 = authorized); it never requests access. Console output can be captured with `open --stdout` / `--stderr` using paths of your choice. `--snapshot <absolute-output.png>` renders a meter-off preview and exits. `--meter-diagnostics` enables local health summaries when launching the main app; it never logs audio samples. A normal second launch activates the existing Audio Bubble instead of opening a second stream.

## Permissions and updates

Microphone permission is required for the optional meter. If access is denied, enable it in System Settings → Privacy & Security → Microphone, then try again. The app shows “mic access needed” and does not repeatedly prompt. It retains your meter preference while blocked.

A local ad hoc build has an identity tied to its exact code. Rebuilding can require a new microphone grant. Keep your working app before replacing it; the bundle identifier alone does not preserve permission. Try new builds when no important recording or call is active.

## License

MIT, copyright Giosound and Audio Bubble contributors. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The source includes all build/test tooling; there are no external packages or bundled recordings.

To regenerate the screenshots and synthetic demo after building, run `swift tools/make-previews.swift assets`. The preview mode makes no device queries, opens no microphone, and does not change preferences.

See [PRIVACY.md](PRIVACY.md), [RELEASE_NOTES.md](RELEASE_NOTES.md), and [CONTRIBUTING.md](CONTRIBUTING.md).
