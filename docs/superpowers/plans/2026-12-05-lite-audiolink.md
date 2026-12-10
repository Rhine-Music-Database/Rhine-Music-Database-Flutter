# Lite AudioLink Implementation Plan

**Goal:** LiteMode uses Flick's Rust/Oboe/UAC2 audio stack end to end while FullMode remains on its original MediaPlayer path.

**Final architecture:** Flutter Lite controllers and UI; Flutter Rust Bridge generated bindings; Flick Rust/Oboe decoder and DSP; Kotlin UAC2 USB host bridge; Lite-only initialization and MethodChannel registration.

## Completed

- [x] Add the Flick submodule and bundle its pinned Rust builder/library.
- [x] Generate/copy the FRB bridge and initialize Rust only from `liteMain`.
- [x] Replace Lite playback with local/HTTP/`content://` Rust engine playback.
- [x] Route EQ, AutoEQ, dynamics, FX, convolution, extended gain and anti-clipping into the native DSP.
- [x] Add manual pause/resume fades with a retained crossfade interface.
- [x] Add all three output engines and AAudio/USB routing.
- [x] Implement UAC2 enumeration, permission, direct USB claims, format negotiation, DSD controls, bit-perfect/raw streams, hardware/system volume, hot-plug recovery and diagnostics.
- [x] Add the built-in Flick AutoEQ catalog, exact parametric application, search, and fixed-revision online lookup.
- [x] Add an Android `ACTION_OPEN_DOCUMENT` impulse-response picker without an extra plugin dependency.
- [x] Align UI copy and controls with actual Flick behavior, including compact-phone layout tests.
- [x] Add debug performance instrumentation for engine start, DSP, UAC2 and AutoEQ.
- [x] Add regression coverage for models, ports, transport, DSP, AutoEQ, UAC2, reconnect and UI.
- [x] Build `app-debug.apk` from `lib/android_entrypoints.dart` with the Rust library and AutoEQ assets.
- [x] Track the Flick pin to upstream `main` (`a5408bc0` → `cb2b505e`, 0.24.0-beta.1, 30 commits). Only `rust_builder` and `assets/autoeq` are consumed, and neither changed, so the FFI surface and the host build are untouched.
- [x] Track the Flick pin to `c6cb115f` (76 further commits). `rust/src` changed the audio, DSD and UAC2 paths while `rust_builder/` and `assets/autoeq/` stayed unchanged; rebase `patches/flick/0001-audio-stream-info.patch` and build through the project Android script.

## Hardware Follow-up

- [ ] Attach a UAC2 DAC and verify PCM 44.1/48/96/192 kHz, DoP/native-DSD if supported, hardware volume, hot unplug/replug and bit-perfect lock.
- [ ] Verify long-running DSP/FX/IR playback for xruns, callback starvation and peak/clipping telemetry.

The current test device has no USB audio hardware, so direct USB transfer cannot be hardware-accepted from this machine.
