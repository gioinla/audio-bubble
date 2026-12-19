# Audio Bubble 1.0.2 local candidate

App version 1.0.2 / build 3, 2026-12-19. Not published or approved for consumer distribution.

- Replace the input/output engine graph with an input-only AudioQueue bound to the selected input UID.
- Output-only changes and unrelated device-list changes no longer restart capture.
- Settle input changes before starting. Notifications cannot bypass failure backoff.
- Limit repeated starts to three in two minutes without sustained healthy buffers, then pause until the user turns the meter off/on.
- Verify built-in microphone capture, meter-off stream closure and same-build permission continuity on one Mac.
- Add input-queue lifecycle, callback, failure and restart-storm tests: 107,014 assertions, including 100,000 simulated events.

The real DJI connection dropped repeatedly during testing. The retry limit worked; stable DJI capture and the MacBook-speaker switching scenario remain unverified. This is not a confirmed Bluetooth fix. No signed/notarized consumer download is available. See [DJI_ROUTING_FIX.md](DJI_ROUTING_FIX.md).

## Previously published: 1.0.1-preview.1

Audio Bubble by Gio · Sculptasonic Free Toys

Source-only developer preview, 2026-12-18. App version 1.0.1 / build 2.

The source-only preview is prepared for musicians and builders comfortable compiling Swift. It includes the real UI rendered with generic names and a clearly labeled synthetic meter demo. There is no signed/notarized consumer download or support response-time promise.

- Rebuild microphone capture after default input or output changes, device-list changes, channel/sample-rate changes, engine configuration changes and wake.
- Debounce device events, retry delayed/unavailable input with backoff capped at 15 seconds, and recover an engine that stops or stops delivering buffers. Silence remains healthy.
- Observe configuration events before starting; tear down asynchronously outside the engine's notification callback. Fence stale tap callbacks and ignore obsolete engine events.
- Cancel capture/recovery while the meter is off; stop during sleep and respect permission state. Permission prompts are limited to one attempt per explicit enable.
- Hide private/hidden engine devices from the chooser, and avoid restarting on engine-created private device inventory noise.
- Validate selected devices, report device/volume failures, disable unsupported output volume changes, and handle all writable channels. Input selection leaves output routing alone; output selection preserves the existing system-alert behavior.
- Support Float32 peak calculation for interleaved and planar mono, stereo and multichannel buffers; preserve hardware channel layout when building the tap format.
- Preserve compact UI, position, meter setting, rate display, login option and shortcuts. Add brief connection/permission status, dismissible control errors and single-instance protection.
- Provide separate build-only tooling, hardware-free regression/stress tests, read-only smoke modes and standalone documentation.

Local builds default to arm64 and ad hoc signing. No signed/notarized consumer app is distributed. Live capture/recovery in this build remains unvalidated; hardware and OS coverage is limited. See TESTING.md before relying on this preview, and CONTRIBUTING.md for development guidance.
