# Validation and remaining coverage

Developer preview 1.0.1-preview.1 / app build 2. Validation date: 2026-12-18.

## Reproducible automated checks

Run `./test.sh`. Result: **108,728 assertions passed**, including **100,000 deterministic simulated events** and **8,487 simulated engine starts**. No real audio input is opened by these tests.

| Area | Method / result |
| --- | --- |
| Enabled/off, permission blocking, delayed permission completion | Recovery policy: no start when off or unauthorized; pending retry cancelled on off |
| Output-only/default-input/configuration/device events | Simulated route invalidation and notification bursts; first recovery deadline retained |
| Bluetooth delay, failed starts, stopped engine | Startup grace, missing-first-buffer detection, bounded 0.5/1/2/4/8/15-second backoff |
| Stalled capture versus silence | Missing-callback detection; continuing zero-amplitude callbacks remain healthy |
| Stream duplication / repeated changes | Fake engine lifecycle stress: maximum one stream, zero when off |
| Stale tap data | Generation fencing prevents an old callback from reviving a stopped meter |
| Callback/UI concurrency | 10,000 concurrent sample updates/reads preserve callback counts |
| PCM formats | Generated Float32 planar/interleaved 1-, 2-, 8-channel buffers at 16, 44.1, 48, 96 kHz, including silence and empty buffers |
| Device controls | Actual setter logic with injected writes: input-only routing; output+alerts; disappearing devices; unsupported direction; hardware failures and partial alert failure |
| Volume | Actual setter logic with injected writes: no unsupported writes, nonfinite rejection, bounds clamping, all eight channels, partial failure surfaced |

The fake lifecycle is a policy test, not an end-to-end AVAudioEngine hardware test. OS notifications, sleep/wake and hardware races are also code-reviewed but still require the acceptance runs below. The simulated count does not represent real device switches.

## Build and read-only smoke checks

- Generic preview mode renders the real UI with fixture device names and synthetic levels, without device reads, microphone access or preferences changes. The 4-second GIF is a simulated display, not a live routing test.
- Candidate compiled with warnings treated as errors; strict signature integrity check passed. Bundle identifier and microphone usage description retained; version changed to 1.0.1 / build 2.
- One Apple silicon Mac, macOS 27.2.1: launched read-only permission and meter-off snapshot modes. Snapshot retained the existing compact panel design.
- Eight-second read-only inventory/model smoke: meter remained off, level stayed zero, and Core Audio reported no active input stream for the candidate. The original meter process remained active.
- Default input, default output and system-alert output were checked before/after. They were not changed. No microphone was unplugged, no Bluetooth state changed, no DAW touched, no voice recording saved.
- Binary architecture and load command: arm64, minimum macOS 14.0. This is a deployment target, not a runtime certification of every supported OS release.
- Ad hoc signature integrity: valid. Developer ID identity: unavailable. Notarization: none. Gatekeeper assessment: rejected. These are separate results; signature integrity does not imply trusted distribution.
- Read-only authorization preflight returned `notDetermined` for the new binary. New-build live capture and visible live meter motion were not verified.

## Hardware acceptance matrix still required

Run these when no important call or recording is active. Record OS, device/driver model, input/output rates and results without recording speech.

- Built-in mic + speakers; Bluetooth mic + built-in speakers; Bluetooth input and output together; delayed Bluetooth connection and reconnect.
- USB/Thunderbolt interfaces, HDMI/digital outputs without volume, virtual devices and user-created aggregate/multi-output devices.
- Mono/stereo/multichannel inputs and differing input/output sample rates; hardware format changes while enabled.
- Switch only output while keeping the same mic; repeat input/output switches; disconnect/reconnect the active device; start with no input device.
- Let the machine sleep and wake, with the meter both on and off. Confirm no duplicate tap and automatic recovery only when enabled.
- Grant/deny/revoke microphone access; disable the meter while a permission dialog is pending; retry after manually granting access.
- Hold silence for several minutes; stop/restart the audio service only in a disposable test environment; watch for excessive retry loops and leaked streams.
- Use multiple recording clients/DAWs/browser sessions. Confirm Audio Bubble follows system defaults and respects apps with explicit device selections.
- Verify all writable volume channels and hardware mute display; check transient device menus, control-error messages, panel dragging, right-click menus and screen/space changes.
- Open at Login, login after restart, multiple launch attempts, quit/reopen, and update/rollback permission continuity using the final signing identity.
- macOS 14 and other intended supported OS versions; Intel only if an Intel build will be offered. Clean-Mac downloaded/quarantined archive validation after signing/notarization.

The public binary release remains blocked until the final signed build has microphone permission and passes the relevant real-hardware checks.
