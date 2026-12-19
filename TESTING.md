# Validation and remaining coverage

Developer preview 1.0.4 / app build 5. Validation date: 2026-12-19. Built-in Mac input/output is the first acceptance target; no broad hardware certification.

## Reproducible automated checks

Run `./test.sh`. Result: **108,903 assertions passed**, including **100,000 deterministic simulated events** and **3,724 simulated capture starts** in the randomized lifecycle test. Additional hour-long simulations exercise persistent failures and changing device identities. No real audio input is opened by these tests.

| Area | Method / result |
| --- | --- |
| Enabled/off, permission blocking, delayed permission completion | Recovery policy: no start when off or unauthorized; pending retry cancelled on off |
| Output-only/default-input/device events | Only input identity/format invalidates capture; notification bursts cannot bypass retry deadlines |
| Bluetooth delay, failed starts, stopped engine | Startup grace, missing-first-buffer detection, bounded 0.5/1/2/4/8/15-second backoff |
| Stalled capture versus silence | Missing-callback detection; continuing zero-amplitude callbacks remain healthy |
| Stream duplication / repeated changes | Fake engine lifecycle stress: maximum one stream, zero when off |
| Restart storm | Earlier replay started 20 times in 40 seconds; revised replay starts three times, then cools down. Notifications cannot bypass cooldown; later probes are automatic and at least a minute apart |
| New input during recovery | A different current input can start while the previous device cools down; global limit is six automatic starts per two minutes; user selections do not tear down a healthy stream |
| Changing displays | Geometry tests preserve a valid position and keep the entire panel reachable after the selected display disappears; no physical monitor was unplugged |
| Input-only queue | Injected create/select/prepare/start/stop/dispose failures; idempotent start; real callback invoked with synthetic buffers; enqueue failure surfaced |
| Stale tap data | Generation fencing prevents an old callback from reviving a stopped meter |
| Callback/UI concurrency | 10,000 concurrent sample updates/reads preserve callback counts |
| PCM formats | Generated Float32 planar/interleaved 1-, 2-, 8-channel buffers at 16, 44.1, 48, 96 kHz, including silence and empty buffers |
| Device controls | Actual setter logic with injected writes: input-only routing; output+alerts; disappearing devices; unsupported direction; hardware failures and partial alert failure |
| Stale selections | Reused numeric device IDs with different UIDs and missing identity produce no writes; matching identity allows one explicit input write |
| Volume | Actual setter logic with injected writes: no unsupported writes, nonfinite rejection, bounds clamping, all eight channels, partial failure surfaced |

The fake lifecycle is a policy test, not a complete AudioQueue hardware test. OS notifications, sleep/wake and hardware races are also code-reviewed but still require the acceptance runs below. The simulated count does not represent real device switches.

## Build and read-only smoke checks

- Generic preview mode renders the real UI with fixture device names and synthetic levels, without device reads, microphone access or preferences changes. The 4-second GIF is a simulated display, not a live routing test.
- Candidate compiled with warnings treated as errors; strict signature integrity check passed. Bundle identifier and microphone usage description retained; version changed to 1.0.4 / build 5.
- One Apple silicon Mac, macOS 27.2.1: launched read-only permission and meter-off snapshot modes. Snapshot retained the existing compact panel design.
- Eight-second read-only inventory/model smoke: meter remained off, level stayed zero, and Core Audio reported no active input stream for the candidate. This smoke preceded installation.
- Binary architecture and load command: arm64, minimum macOS 14.0. This is a deployment target, not a runtime certification of every supported OS release.
- Ad hoc signature integrity: valid. Developer ID identity: unavailable. Notarization: none. Gatekeeper assessment: rejected. These are separate results; signature integrity does not imply trusted distribution.
- A fresh microphone grant was required and supplied through the normal macOS prompt during authorized local installation. A same-build relaunch retained access.

## Real hardware results on one Mac (input-only build 3)

- Built-in microphone plus built-in speakers: input stream active, Audio Bubble output stream inactive, fresh buffers with nonzero signal and a visibly moving meter.
- Meter off: Audio Bubble input and output inactive. Turning it back on resumed capture. Quit/reopen retained permission and resumed capture.
- Built-in speaker and alert defaults stayed selected during the built-in-microphone checks.
- A real DJI connection appeared and disappeared repeatedly. Three short-lived input starts delivered buffers but no observed nonzero signal before the meter paused. Bluetooth system logs reported transport sync timeouts/disconnection.
- With Audio Bubble closed, the DJI was unavailable and a connection attempt failed. The requested DJI input plus built-in speaker switching test could not be completed. The cause of the connection failure is not established.
- A later DJI connection delivered silent buffers for about 96 seconds. One output-only switch to built-in speakers preserved capture without a restart; speakers held for about 39 seconds with DJI input until the DJI disappeared, and stayed selected afterward. The meter followed the system's built-in microphone and resumed nonzero capture. Repeated switching and a live nonzero DJI signal remain unverified; the user could not perform the physical sound check.
- Built-in input, speakers, alerts and the enabled meter preference were restored. No DAW, other app or firmware was changed; no voice audio was saved.

These are limited acceptance observations, not hardware certification. The DJI issue remains open; do not promote this candidate as a verified fix.

The user later reported that the DJI battery was depleted and charging. Built-in microphone/speaker behavior is the first acceptance target. The depleted-battery report is useful context, not a controlled determination of every earlier routing failure.

## Final local acceptance: 1.0.4 / build 5

- Installed locally with a normal microphone permission grant. Built-in mic capture delivered fresh buffers and nonzero signal; the app's own Core Audio output stream remained inactive.
- Meter off closed its input stream; on resumed capture. The system's input, speaker and alert choices stayed on the built-in devices.
- A real pointer drag on the new grab bar moved the panel by 50 points horizontally and 30 vertically. Clicking × terminated the app and removed its Core Audio process object.
- Reopening retained microphone permission, the enabled meter preference and the new panel position. Only one normal Audio Bubble instance remained running.
- Native input/output menus were exercised on build 4 with six explicit re-selections of the existing built-in devices; no capture restart occurred. These are not six switches across different hardware. Build 5 retains those anchored selectors and separates status/rate text so the menu implementation cannot hide it.
- Native generic snapshots and a synthetic animation were regenerated and visually reviewed. They use fixture names, no real device identifiers, and no microphone capture.
- The long cooldown, reconnect, changing-identity and display-removal cases are simulated. A physical sleep/wake, unplugged monitor, other audio interface and charged-DJI signal test were not performed.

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
