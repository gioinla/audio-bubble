# Input-only routing candidate — local, not released

Version 1.0.2 / build 3. This branch is not a confirmed DJI fix and has not been installed or published. Website promotion is paused pending hardware acceptance.

## Problem

A user-selected speaker output repeatedly changed back to a Bluetooth microphone's output. The available system logs show repeated Bluetooth device recreation and automatic transient input/output selection, alongside capture format failures and restarts. These logs establish the symptoms but do not prove which client or hardware condition initiated the Bluetooth reconnects.

The earlier source preview also had a reproducible safety gap: repeated configuration events could bypass failure backoff. A hardware-free replay opened capture 20 times in 40 simulated seconds.

## Changes

- Replace AVAudioEngine's default input/output graph with an AudioQueue input capture bound to the current input device UID. The capture API has no output queue and no system-default setters.
- Do not restart capture for output-only changes or unrelated device-list refreshes. Monitor input identity, sample rate/channels, stream-running state and delivered buffers.
- Wait for input changes to settle. Device notifications cannot shorten an existing failure retry deadline.
- Limit repeated input starts to three in two minutes without a minute of stable buffers. Then pause the meter, preserve its setting and require explicit off/on to retry. Device notifications cannot unpause it.
- Input unavailable: wait without opening a queue or consuming capture attempts. Silence with callbacks stays healthy.
- Keep output selection user-controlled. No automatic route rewrites or persistent output locks were added.

## Checks

Software tests pass, including the reproduced restart loop (20 starts before, three then paused after), output-only refreshes, delayed input readiness, callback heartbeat and peak handling, stale callbacks, fake input-queue setup/start/stop/disposal, injected failures and 100,000 simulated events.

Read-only launch with the meter off opens no input stream. The installed app and system audio routes remain unchanged. These tests do not establish real Bluetooth or external-interface reliability.

## Required hardware acceptance

With no important call or recording active and permission granted to the candidate:

1. Observe the DJI and MacBook-speaker route with Audio Bubble closed as a baseline.
2. Launch the candidate with meter off; select MacBook speakers and verify the choice stays for at least a minute.
3. Enable the meter on DJI input, verify visible level movement and that MacBook speakers remain selected. Confirm Core Audio reports candidate input active and output inactive.
4. Repeat a bounded number of explicit speaker choices and meter toggles, including an output-only change. Watch defaults, capture counts, reconnects and timeouts. Stop immediately if routing starts oscillating.
5. Compare meter-off and app-closed behavior if any problem remains. Do not assume Audio Bubble caused a system-wide reconnect solely because it also reacted to it.

Do not replace the published preview or promote the website as working until this acceptance test passes. No microphone recording is needed.
