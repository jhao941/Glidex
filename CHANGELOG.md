# Changelog

All notable changes to Glidex will be documented in this file.

## 0.2.2 - 2026-12-12

- Decline Simulators running iOS 27 or later with a clear menu bar status and
  CLI error. Simulators running iOS 26 or earlier are unaffected, including
  under Xcode 27.
- Fix touches being silently dropped on some Simulator boots under Xcode 27.
  Glidex addressed the main screen with a fixed legacy target that newer
  SimulatorKit builds no longer register reliably; it now addresses the
  integrated screen by ID, as SimulatorKit itself does. Older Xcode versions
  keep the legacy target.
- Remove the experimental `digitizer-tap` and `swift-probe` commands, and make
  `glidex probe` check only what Glidex uses so it passes under Xcode 27.
- Keep the framework-built single-touch message intact instead of rebuilding
  it from a partial layout.
- Fix `glidex recordings replay` exiting before the final touch-up was sent,
  which could leave a contact held down in the Simulator.
- Fix the overlay disappearing behind Device Hub, and input stopping with it,
  after clicking one of Device Hub's own controls such as Home.
- Fix external commands such as `simctl` never returning when every thread in
  the shared pool was already waiting on one.

## 0.2.1 - 2026-07-26

- Increase the default Direct Touch limit from five to ten contacts, including
  recording and replay validation.
- Document the environment-specific observation that an iPhone 17 Pro
  Simulator running iOS 27 beta 4 delivered up to twenty simultaneous contacts,
  and identify the limits to change for further experiments.
- Improve release preflight behavior and disk image compatibility across macOS
  tool versions.

## 0.2.0 - 2026-07-17

- Follow the focused Simulator or Device Hub window across different booted
  devices, with pinning, manual selection, and atomic target switching.
- Persist calibration independently for each host, device, orientation, and
  display scale.
- Add a recording library with rename, delete, import/export, playback speed,
  and looping.
- Add compatibility self-checks and ZIP diagnostics export with recent logs.
- Add Simplified Chinese localization for the menu bar and management windows.
- Add repository-managed versions and an optional Developer ID, notarization,
  checksum, and GitHub Release workflow.

## 0.1.0 - Unreleased

- Add Device Hub and legacy Simulator attachment.
- Add Navigate, Direct Touch, Point, and Edge input modes.
- Support click, long press, drag, swipe, pinch, rotation, and up to five
  Direct Touch contacts.
- Add anchor and active-touch indicators with configurable border visibility.
- Add versioned JSON gesture recording, local storage, file selection, and
  deterministic replay.
- Add diagnostics, input constraints, reconnect controls, and Direct Touch
  keyboard switching.
- Add a small injection and recording replay CLI.
