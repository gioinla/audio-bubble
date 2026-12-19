# Input-only routing investigation

The input-only change was first tested in version 1.0.2 / build 3 on 2026-12-19, with a fresh microphone grant and a preserved rollback copy. Version 1.0.4 retains that capture backend and adds automatic cooldown probes, native controls and a draggable translucent panel. The built-in Mac setup is the initial acceptance target. This is not a confirmed fix for every DJI or Bluetooth configuration.

## Problem

A user-selected speaker output repeatedly changed back to a Bluetooth microphone's output. The available system logs show repeated Bluetooth device recreation and automatic transient input/output selection, alongside capture format failures and restarts. These logs establish the symptoms but do not prove which client or hardware condition initiated the Bluetooth reconnects.

The earlier source preview also had a reproducible safety gap: repeated configuration events could bypass failure backoff. A hardware-free replay opened capture 20 times in 40 simulated seconds.

## Changes

- Replace AVAudioEngine's default input/output graph with an AudioQueue input capture bound to the current input device UID. The capture API has no output queue and no system-default setters.
- Do not restart capture for output-only changes or unrelated device-list refreshes. Monitor input identity, sample rate/channels, stream-running state and delivered buffers.
- Wait for input changes to settle. Device notifications cannot shorten an existing failure retry deadline.
- Limit repeated starts for one input to three without a minute of stable buffers. Build 3 then required an explicit retry. Build 5 instead waits at least a minute and makes single automatic probes, with a global six-start/two-minute limit. Device notifications cannot bypass cooldowns. A different current input can recover separately.
- Input unavailable: wait without opening a queue or consuming capture attempts. Silence with callbacks stays healthy.
- Keep output selection user-controlled. No automatic route rewrites or persistent output locks were added.

## Checks

Software tests pass, including the reproduced restart loop (20 starts before, three then paused after), output-only refreshes, delayed input readiness, callback heartbeat and peak handling, stale callbacks, fake input-queue setup/start/stop/disposal, injected failures and 100,000 simulated events.

Built-in microphone capture passed on one Apple silicon Mac: fresh buffers and nonzero signal were observed, Core Audio reported input active and output inactive, meter off closed capture, and a same-build relaunch retained permission and resumed capture. The built-in speaker and alert routes stayed selected during those checks.

A DJI connection then appeared and disappeared repeatedly. The candidate started capture three times and paused, as designed. Short-lived buffers arrived, but no nonzero signal was observed before disconnection. Bluetooth system logs reported transport sync timeouts and disconnection. After Audio Bubble was closed, the microphone was unavailable and a connection attempt did not succeed. This is insufficient to attribute the disconnection to a single client.

On a later connection, the DJI supplied continuous silent buffers for about 96 seconds. One authorized output-only change from DJI to built-in speakers preserved the same capture session: no meter restart, Core Audio input active and Audio Bubble output inactive. Built-in speakers remained selected for roughly 39 seconds with DJI input, until the DJI disappeared; the app then followed the system's built-in microphone and resumed nonzero metering. Speakers remained selected afterward. This is a partial live routing check, not a completed repeated-switch or live-DJI-signal test. The user could not physically unmute/speak into the DJI for verification.

No voice audio was saved. Final routes match the initial built-in input, speakers and alerts, with the meter enabled. Full DJI/speaker acceptance remains blocked on a stable connection and a live signal check.

## Required hardware acceptance

With no important call or recording active and permission granted to the candidate:

1. Observe the DJI and MacBook-speaker route with Audio Bubble closed as a baseline.
2. Launch the candidate with meter off; select MacBook speakers and verify the choice stays for at least a minute.
3. Enable the meter on DJI input, verify visible level movement and that MacBook speakers remain selected. Confirm Core Audio reports candidate input active and output inactive.
4. Repeat a bounded number of explicit speaker choices and meter toggles, including an output-only change. Watch defaults, capture counts, reconnects and timeouts. Stop immediately if routing starts oscillating.
5. Compare meter-off and app-closed behavior if any problem remains. Do not assume Audio Bubble caused a system-wide reconnect solely because it also reacted to it.

Do not describe DJI reliability or broad interface compatibility as verified until the relevant acceptance tests pass. The user subsequently reported a depleted DJI battery and chose built-in Mac input/output as the first supported test target. No microphone recording is needed.
