# Privacy

Audio Bubble has no analytics, telemetry, account, network requests, cloud service, or audio recording/export feature. It does not send messages or upload files.

When the optional microphone meter is enabled and permission is granted, an input-only AudioQueue briefly examines audio buffers in memory to calculate the peak. It retains only a peak, callback timestamp, callback count, and an indication that a signal was observed. Buffers are not written to disk. Turning the meter off stops and disposes the input queue and clears this state. The app also reads device names, capabilities, sample rates, output volume and mute state from Core Audio.

The meter preference and panel position live in normal local macOS preferences. Open at Login uses macOS Service Management. Device/volume writes happen only in response to selecting a device or dragging the output bar. Automatic recovery never chooses a device or changes gain/mute.

Local system logs contain start/retry errors and device names. Optional `--meter-diagnostics` logs include build number, enabled/running status, input name, buffer count, heartbeat freshness and whether a non-silent signal was seen; there are no samples or transcripts. Review logs before sharing, since device names can contain identifiers. Diagnostic tools print local device/process information only when run. Standard macOS crash reporting and permission management are controlled by the OS.
