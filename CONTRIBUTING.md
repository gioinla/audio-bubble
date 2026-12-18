# Building and contributing

Audio Bubble by Gio is part of Sculptasonic Free Toys. Show Gio what you make, and share focused fixes or useful test results. This developer preview is provided as-is, with no promised support response time, holiday coverage or maintenance schedule.

Run `./test.sh` and `./build.sh` before submitting a change. Tests must not change the developer's audio devices or open a real microphone. Keep synthetic previews clearly labeled. Preserve the compact UI, off-means-no-capture behavior and user-controlled routing.

Report device model, macOS version, steps and expected/actual behavior without recordings, account data, serial numbers or personal file paths. Run disruptive hardware tests only when no important call or recording is active. The remaining acceptance matrix is in TESTING.md.

This repository distributes source only. A future consumer app needs Developer ID signing, hardened runtime and suitable microphone entitlement, notarization, clean-Mac Gatekeeper validation, real microphone/recovery testing and update-permission checks. Do not add signing credentials, certificates, compiled apps or private logs to the repository. No security bypass is part of the project.

All original project code is MIT licensed. Preserve the notice and identify any third-party code/assets and their terms before proposing additions.
