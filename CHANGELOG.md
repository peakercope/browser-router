# Changelog

All notable changes to Browser Router are documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-11-27

First public release.

### Added

- Routes each link to a browser chosen **by the app that opened it**. Set Browser Router as the default web browser and add rules such as *Slack → Microsoft Edge*. Links from apps without a rule open in a fallback browser (Safari by default).
- Reliable source detection from the sending process of each link request. Rules apply only when the sender is the app itself or a helper inside it. Unknown senders always go to the fallback browser.
- An optional, less reliable match for programs started by a rule's app, such as `open` in VS Code's terminal. Off by default.
- Links are passed on unchanged, including query parameters and fragments. Several links at once and HTML files are handled too.
- A menu-bar menu: routing on/off, default-browser status, fallback browser, rules, recently routed links (hosts only), installed browsers (click to copy a bundle ID), Open and Reload Configuration, Refresh Browsers.
- Settings:
  - **General:** routing toggle, fallback browser, default-browser status, Launch at Login, notifications on routing errors, and the optional parent-process match.
  - **Rules:** add, edit, enable, disable and remove rules, with a searchable list of installed apps, **Choose App…** and **Enter Bundle ID…**.
  - **Diagnostics:** status, a **Test Source Detection** tool, recent routing events, and **Copy Diagnostic Report** (no URLs or hosts).
- Automatic discovery of installed browsers.
- When a rule's browser is missing or fails to open: a notification with **Open in ‹fallback›** and **Copy Link**, or an alert when notifications are off or not allowed.
- A JSON configuration file in `~/Library/Application Support/BrowserRouter/config.json` that you can edit by hand and that is reloaded automatically.
  - Malformed files, and files from a newer version, are never overwritten.
  - Unknown keys are kept.
  - Future format changes are upgraded automatically, with a backup of the original file.
- No network access, no telemetry, no stored browsing history.
- A universal app (Apple silicon and Intel) for macOS 14 or later, distributed as a disk image with a SHA-256 checksum.

### Known limitations

- **Not notarized; ad-hoc signed.** macOS blocks the first launch and the first launch after every update. Approve it in **System Settings → Privacy & Security → Open Anyway**, which needs Touch ID or an administrator password.
- **Tested only on macOS 27.2 on Apple silicon.** macOS 14–26 and Intel Macs are supported but untested.
- Short-lived senders (command-line tools, scripts, `open`) can't be identified, so their links open in the fallback browser.
- Apps that open links in a built-in or fixed browser can't be routed (for example VS Code with `workbench.externalBrowser` set).
- Rules are per app only. There are no rules by domain or URL.
- When notifications are off or not allowed, a routing-error alert blocks other links until it's closed.
- Pending notification choices are cancelled when the app quits.
- Diagnostics are kept in memory only.
- No automatic updates and no update check.
- Memory use can stay around 50–60 MB after the Settings window has been opened (about 20 MB otherwise).
- Plain, unsigned disk image.
- English only.

### Notes

- Install by dragging the app from the disk image to Applications, then follow the [Install](README.md#install) steps to get past Gatekeeper.
- The binary is universal (arm64 and x86_64). The Intel build is compiled from the same source but hasn't been tested on an Intel Mac.

[1.0.0]: https://github.com/peakercope/browser-router/releases/tag/v1.0.0
